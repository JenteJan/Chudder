import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax_plus/iconsax_plus.dart';
import 'package:intl/intl.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/providers/edit_item_provider.dart';
import 'package:chudder/screens/settings/settings_list_tile.dart';
import 'package:chudder/screens/shared/focused_outlined_text_field.dart';
import 'package:chudder/screens/shared/outlined_text_field.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/jelly_id.dart';
import 'package:chudder/util/list_extensions.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/look_choice_chips.dart';
import 'package:chudder/widgets/shared/look_icon_button.dart';
import 'package:chudder/util/string_extensions.dart';
import 'package:chudder/widgets/shared/adaptive_date_picker.dart';
import 'package:chudder/widgets/shared/enum_selection.dart';
import 'package:chudder/widgets/shared/item_actions.dart';
import 'package:chudder/widgets/shared/look_link_button.dart';
import 'package:chudder/widgets/shared/look_tile.dart';

import 'package:chudder/widgets/shared/look_spinner.dart';
class EditFields extends ConsumerStatefulWidget {
  final Map<String, dynamic> fields;
  final Map<String, dynamic>? json;
  const EditFields({
    required this.fields,
    required this.json,
    super.key,
  });

  @override
  ConsumerState<ConsumerStatefulWidget> createState() => _EditGeneralState();
}

class _EditGeneralState extends ConsumerState<EditFields> {
  /// The field being typed in, whose text the server's value does not
  /// overwrite while it is.
  String? currentEditingKey;
  List<String> expandedKeys = [];

  final personName = TextEditingController();
  PersonKind personType = PersonKind.actor;
  final personRole = TextEditingController();

  /// Every field's controller, made once and disposed with the editor: made
  /// in build, a new one each rebuild was never disposed, and an "add" field
  /// lost what was typed into it whenever anything else changed.
  final Map<String, TextEditingController> _controllers = {};

  /// The controller of the field for [key], showing [text] - the value as it
  /// is now - unless that field is the one being typed in.
  TextEditingController _field(String key, String text) {
    final controller = _controllers.putIfAbsent(key, () => TextEditingController(text: text));
    if (currentEditingKey != key && controller.text != text) controller.text = text;
    return controller;
  }

  /// The controller of an input of the editor's own (an "add" field), empty
  /// until typed in.
  TextEditingController _input(String key) => _controllers.putIfAbsent(key, TextEditingController.new);

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    personName.dispose();
    personRole.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            shrinkWrap: true,
            children: [
              if (widget.json != null)
                ...widget.fields.entries.map(
                  (e) {
                    final keyLabel = e.key.toUpperCaseSplit();
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: switch (e.value) {
                        Map<String, bool> _ => Builder(builder: (context) {
                            final map = e.value as Map<String, bool>;
                            return SettingsListTile(
                              label: Text(keyLabel),
                              trailing: EnumBox(
                                current: map.entries.firstWhereOrNull((element) => element.value == true)?.key ?? "",
                                itemBuilder: (context) => [
                                  ItemActionButton(
                                    label: const Text(""),
                                    action: () => ref.read(editItemProvider.notifier).updateField(MapEntry(e.key, "")),
                                  ),
                                  ...map.entries.map(
                                    (mapEntry) => ItemActionButton(
                                      label: Text(mapEntry.key),
                                      action: () => ref
                                          .read(editItemProvider.notifier)
                                          .updateField(MapEntry(e.key, mapEntry.key)),
                                    ),
                                  )
                                ],
                              ),
                            );
                          }),
                        List<String> _ => Padding(
                            padding: const EdgeInsets.symmetric(vertical: 21),
                            child: Builder(builder: (context) {
                              final expanded = expandedKeys.contains(e.key);
                              final list = e.value as List<String>;
                              return Card(
                                child: InkWell(
                                  onTap: () => setState(() => expandedKeys = expandedKeys.toggle(e.key)),
                                  child: Padding(
                                    padding: const EdgeInsets.all(12.0),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Text(
                                              keyLabel,
                                              style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                                            ),
                                            const Spacer(),
                                            LookIconButton(
                                              tooltip: expanded ? context.localized.showLess : context.localized.showMore,
                                              onTap: () =>
                                                  setState(() => expandedKeys = expandedKeys.toggle(e.key)),
                                              icon: Icon(expanded
                                                  ? Icons.keyboard_arrow_up_rounded
                                                  : Icons.keyboard_arrow_down_rounded),
                                            )
                                          ],
                                        ),
                                        if (expanded) ...{
                                          const SizedBox(height: 6),
                                          // Each one a chip that removes it, its remove mark
                                          // beside its name: a bare "-" at the row's far end
                                          // sat a dialog's width away from what it removed.
                                          Wrap(
                                            spacing: 8,
                                            runSpacing: 8,
                                            children: [
                                              for (final genre in list)
                                                LookChip(
                                                  tooltip: context.localized.delete,
                                                  icon: const Icon(LookCloseButton.glyph),
                                                  label: Text(genre.toString()),
                                                  onTap: () => ref.read(editItemProvider.notifier).updateField(
                                                        MapEntry(e.key, list..remove(genre)),
                                                      ),
                                                ),
                                            ],
                                          ),
                                          const SizedBox(height: 8),
                                          OutlinedTextField(
                                            label: context.localized.add,
                                            controller: _input('${e.key}.add'),
                                            onSubmitted: (value) {
                                              ref.read(editItemProvider.notifier).updateField(
                                                    MapEntry(e.key, list..add(value)),
                                                  );
                                              _input('${e.key}.add').clear();
                                            },
                                          )
                                        },
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            }),
                          ),
                        List<Person> _ => Padding(
                            padding: const EdgeInsets.symmetric(vertical: 21),
                            child: Builder(builder: (context) {
                              final expanded = expandedKeys.contains(e.key);
                              final list = e.value as List<Person>;

                              List<Map<String, dynamic>> listToMap(List<Person> people) {
                                return people.map((e) => e.toPerson().toJson()).toList();
                              }

                              return Card(
                                child: InkWell(
                                  onTap: () => setState(() => expandedKeys = expandedKeys.toggle(e.key)),
                                  child: Padding(
                                    padding: const EdgeInsets.all(12.0),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Text(
                                              keyLabel,
                                              style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                                            ),
                                            const Spacer(),
                                            LookIconButton(
                                              tooltip: expanded ? context.localized.showLess : context.localized.showMore,
                                              onTap: () =>
                                                  setState(() => expandedKeys = expandedKeys.toggle(e.key)),
                                              icon: Icon(expanded
                                                  ? Icons.keyboard_arrow_up_rounded
                                                  : Icons.keyboard_arrow_down_rounded),
                                            )
                                          ],
                                        ),
                                        if (expanded) ...{
                                          const SizedBox(height: 6),
                                          ...list.map(
                                            (person) => Padding(
                                              padding: const EdgeInsets.symmetric(vertical: 6),
                                              child: Row(
                                                children: [
                                                  SizedBox(
                                                    height: 50,
                                                    width: 50,
                                                    child: Card(
                                                      elevation: 2,
                                                      color: Theme.of(context).colorScheme.onPrimary,
                                                      child: Center(
                                                        child: Text(
                                                          person.name.getInitials(),
                                                          style: Theme.of(context)
                                                              .textTheme
                                                              .bodyMedium
                                                              ?.copyWith(fontWeight: FontWeight.bold),
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                  const SizedBox(width: 6),
                                                  Column(
                                                    crossAxisAlignment: CrossAxisAlignment.start,
                                                    children: [
                                                      Text(person.name),
                                                      Opacity(
                                                        opacity: 0.65,
                                                        child: Text(person.role.isNotEmpty
                                                            ? "${person.role} (${person.type}) "
                                                            : person.type?.value ?? ""),
                                                      ),
                                                    ],
                                                  ),
                                                  const Spacer(),
                                                  LookIconButton(
                                                      tooltip: context.localized.delete,
                                                      onTap: () {
                                                        ref.read(editItemProvider.notifier).updateField(
                                                            MapEntry(e.key, listToMap(list..remove(person))));
                                                      },
                                                      icon: const Icon(Icons.remove_rounded))
                                                ],
                                              ),
                                            ),
                                          ),
                                          const SizedBox(height: 16),
                                          Row(
                                            children: [
                                              Expanded(
                                                child: OutlinedTextField(
                                                  label: context.localized.name,
                                                  controller: personName,
                                                ),
                                              ),
                                              const SizedBox(width: 16),
                                              Flexible(
                                                child: EnumBox<PersonKind>(
                                                  current: personType.name.toUpperCaseSplit(),
                                                  itemBuilder: (context) => [
                                                    ...PersonKind.values
                                                        .whereNot(
                                                            (element) => element == PersonKind.swaggerGeneratedUnknown)
                                                        .map(
                                                          (entry) => ItemActionButton(
                                                            label: Text(entry.name.toUpperCaseSplit()),
                                                            action: () {
                                                              setState(() {
                                                                personType = entry;
                                                              });
                                                            },
                                                          ),
                                                        )
                                                  ],
                                                ),
                                              ),
                                              const SizedBox(width: 16),
                                              LookIconButton(
                                                tooltip: context.localized.add,
                                                onTap: () {
                                                  ref.read(editItemProvider.notifier).updateField(MapEntry(
                                                      e.key,
                                                      listToMap(list
                                                        ..add(
                                                          Person(
                                                            id: jellyId,
                                                            name: personName.text,
                                                            type: personType,
                                                            role: personRole.text,
                                                          ),
                                                        ))));
                                                  setState(() {
                                                    personName.text = "";
                                                    personType = PersonKind.actor;
                                                    personRole.text = "";
                                                  });
                                                },
                                                icon: const Icon(Icons.add_rounded),
                                              )
                                            ],
                                          ),
                                        },
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            }),
                          ),
                        List<ExternalUrls> _ => Padding(
                            padding: const EdgeInsets.symmetric(vertical: 21),
                            child: Builder(builder: (context) {
                              final expanded = expandedKeys.contains(e.key);
                              final list = e.value as List<ExternalUrls>;
                              final name = _input('${e.key}.name');
                              final url = _input('${e.key}.url');
                              return Card(
                                child: InkWell(
                                  onTap: () => setState(() => expandedKeys = expandedKeys.toggle(e.key)),
                                  child: Padding(
                                    padding: const EdgeInsets.all(12.0),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Text(
                                              keyLabel,
                                              style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                                            ),
                                            const Spacer(),
                                            LookIconButton(
                                              tooltip: expanded ? context.localized.showLess : context.localized.showMore,
                                              onTap: () =>
                                                  setState(() => expandedKeys = expandedKeys.toggle(e.key)),
                                              icon: Icon(expanded
                                                  ? Icons.keyboard_arrow_up_rounded
                                                  : Icons.keyboard_arrow_down_rounded),
                                            )
                                          ],
                                        ),
                                        if (expanded) ...{
                                          const SizedBox(height: 6),
                                          ...list.map(
                                            (externalUrl) => Row(
                                              children: [
                                                Text(externalUrl.name),
                                                const Spacer(),
                                                LookLinkButton(
                                                  url: externalUrl.url,
                                                  role: LookRole.plain,
                                                  height: 40,
                                                  tooltip: context.localized.openInBrowser,
                                                  icon: const Icon(Icons.open_in_browser_rounded, size: 24),
                                                ),
                                                LookIconButton(
                                                    tooltip: context.localized.delete,
                                                    onTap: () {
                                                      ref.read(editItemProvider.notifier).updateField(
                                                            MapEntry(
                                                                e.key,
                                                                (list..remove(externalUrl))
                                                                    .map((e) => e.toMap())
                                                                    .toList()),
                                                          );
                                                    },
                                                    icon: const Icon(Icons.remove_rounded))
                                              ],
                                            ),
                                          ),
                                          Row(
                                            children: [
                                              Flexible(
                                                child: OutlinedTextField(
                                                  label: context.localized.name,
                                                  controller: name,
                                                ),
                                              ),
                                              const SizedBox(width: 16),
                                              Flexible(
                                                child: OutlinedTextField(
                                                  label: context.localized.url,
                                                  controller: url,
                                                ),
                                              ),
                                              const SizedBox(width: 16),
                                              LookIconButton(
                                                tooltip: context.localized.add,
                                                onTap: () {
                                                  ref.read(editItemProvider.notifier).updateField(
                                                        MapEntry(
                                                            e.key,
                                                            (list
                                                                  ..add(
                                                                    ExternalUrls(name: name.text, url: url.text),
                                                                  ))
                                                                .map((e) => e.toMap())
                                                                .toList()),
                                                      );
                                                  name.clear();
                                                  url.clear();
                                                },
                                                icon: const Icon(Icons.add_rounded),
                                              )
                                            ],
                                          ),
                                        },
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            }),
                          ),
                        List<Studio> _ => Padding(
                            padding: const EdgeInsets.symmetric(vertical: 21),
                            child: Builder(builder: (context) {
                              final expanded = expandedKeys.contains(e.key);

                              final list = e.value as List<Studio>;

                              void setMapping(List<Studio> newList) {
                                ref.read(editItemProvider.notifier).updateField(
                                      MapEntry(e.key, newList.map((e) => e.toMap()).toList()),
                                    );
                              }

                              return Card(
                                child: InkWell(
                                  onTap: () => setState(() => expandedKeys = expandedKeys.toggle(e.key)),
                                  child: Padding(
                                    padding: const EdgeInsets.all(12.0),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Text(
                                              keyLabel,
                                              style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                                            ),
                                            const Spacer(),
                                            LookIconButton(
                                              tooltip: expanded ? context.localized.showLess : context.localized.showMore,
                                              onTap: () =>
                                                  setState(() => expandedKeys = expandedKeys.toggle(e.key)),
                                              icon: Icon(expanded
                                                  ? Icons.keyboard_arrow_up_rounded
                                                  : Icons.keyboard_arrow_down_rounded),
                                            )
                                          ],
                                        ),
                                        if (expanded) ...[
                                          const SizedBox(height: 6),
                                          ...list.map(
                                            (studio) => Row(
                                              children: [
                                                Text(studio.name),
                                                const Spacer(),
                                                LookIconButton(
                                                    tooltip: context.localized.delete,
                                                    onTap: () => setMapping(list..remove(studio)),
                                                    icon: const Icon(Icons.remove_rounded))
                                              ],
                                            ),
                                          ),
                                          const SizedBox(height: 6),
                                          OutlinedTextField(
                                            label: context.localized.add,
                                            controller: _input('${e.key}.add'),
                                            onSubmitted: (value) {
                                              setMapping(list..add(Studio(id: jellyId, name: value)));
                                              _input('${e.key}.add').clear();
                                            },
                                          )
                                        ]
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            }),
                          ),
                        int value => Builder(builder: (context) {
                            final controller = _field(e.key, value.toString());
                            return FocusedOutlinedTextField(
                              label: switch (e.key) {
                                "IndexNumber" => context.localized.editEpisodeNumber,
                                "ParentIndexNumber" => context.localized.editSeasonNumber,
                                _ => keyLabel,
                              },
                              controller: controller,
                              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                              onFocus: (focused) => currentEditingKey = focused ? e.key : null,
                              onSubmitted: (value) {
                                final newYear = int.tryParse(value);
                                if (newYear != null) {
                                  ref.read(editItemProvider.notifier).updateField(
                                        MapEntry(e.key, newYear),
                                      );
                                }
                              },
                              keyboardType: TextInputType.number,
                              onChanged: (value) {
                                currentEditingKey = e.key;
                                final newYear = int.tryParse(value);
                                if (newYear != null) {
                                  ref.read(editItemProvider.notifier).updateField(
                                        MapEntry(e.key, newYear),
                                      );
                                }
                              },
                            );
                          }),
                        double value => Builder(builder: (context) {
                            final controller = _field(e.key, value.toString());
                            return FocusedOutlinedTextField(
                              label: keyLabel,
                              controller: controller,
                              onFocus: (focused) => currentEditingKey = focused ? e.key : null,
                              onSubmitted: (newValue) {
                                final newRating = double.tryParse(newValue);
                                if (newRating != null) {
                                  ref.read(editItemProvider.notifier).updateField(
                                        MapEntry(e.key, newRating),
                                      );
                                } else {
                                  controller.text = value.toString();
                                }
                              },
                              keyboardType: TextInputType.number,
                            );
                          }),
                        DateTime _ => Row(
                            children: [
                              Flexible(
                                child: FocusedOutlinedTextField(
                                  label: keyLabel,
                                  onTap: () async {
                                    FocusScope.of(context).requestFocus(FocusNode());
                                    final newDate = await showAdaptiveDatePicker(
                                      context,
                                      initialDateTime: e.value,
                                    );
                                    if (newDate == null) return;
                                    ref
                                        .read(editItemProvider.notifier)
                                        .updateField(MapEntry(e.key, newDate.toIso8601String()));
                                  },
                                  controller: _field(e.key, DateFormat.yMMMEd().format(e.value as DateTime)),
                                ),
                              ),
                              const SizedBox(width: 12),
                              LookIconButton(
                                  tooltip: MaterialLocalizations.of(context).datePickerHelpText,
                                  onTap: () async {
                                    final newDate = await showDatePicker(
                                      context: context,
                                      currentDate: DateTime.now(),
                                      initialDate: e.value,
                                      firstDate: DateTime(1950),
                                      lastDate: DateTime(2100),
                                    );
                                    if (newDate == null) return;
                                    ref
                                        .read(editItemProvider.notifier)
                                        .updateField(MapEntry(e.key, newDate.toIso8601String()));
                                  },
                                  icon: const Icon(IconsaxPlusLinear.calendar_2))
                            ],
                          ),
                        DisplayOrder _ => Builder(builder: (context) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SettingsListTile(
                                  label: Text(keyLabel),
                                  trailing: EnumBox(
                                    current: (e.value as DisplayOrder).value.toUpperCaseSplit(),
                                    itemBuilder: (context) => DisplayOrder.values
                                        .map(
                                          (mapEntry) => ItemActionButton(
                                            label: Text(mapEntry.value.toUpperCaseSplit()),
                                            action: () => ref
                                                .read(editItemProvider.notifier)
                                                .updateField(MapEntry(e.key, mapEntry.value)),
                                          ),
                                        )
                                        .toList(),
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 12),
                                  child: Text(context.localized.editDisplayOrderDesc),
                                )
                              ],
                            );
                          }),
                        ShowStatus _ => Builder(builder: (context) {
                            return SettingsListTile(
                              label: Text(keyLabel),
                              trailing: EnumBox(
                                current: (e.value as ShowStatus).value,
                                itemBuilder: (context) => ShowStatus.values
                                    .map(
                                      (mapEntry) => ItemActionButton(
                                        label: Text(mapEntry.value),
                                        action: () => ref
                                            .read(editItemProvider.notifier)
                                            .updateField(MapEntry(e.key, mapEntry.value)),
                                      ),
                                    )
                                    .toList(),
                              ),
                            );
                          }),
                        bool _ => SettingsListTile(
                            label: Text(keyLabel),
                            // The row is the control; the switch is its picture.
                            onTap: () =>
                                ref.read(editItemProvider.notifier).updateField(MapEntry(e.key, !(e.value as bool))),
                            trailing: LookStateMark(kind: LookMarkKind.toggle, value: e.value as bool),
                          ),
                        Duration _ => Builder(builder: (context) {
                            final valueInMinutes = (e.value as Duration).inMinutes.toString();
                            final controller = _field(e.key, valueInMinutes);
                            return FocusedOutlinedTextField(
                              label: keyLabel,
                              controller: controller,
                              onFocus: (focused) => currentEditingKey = focused ? e.key : null,
                              keyboardType: TextInputType.number,
                              onSubmitted: (value) {
                                final newMinutes = int.tryParse(value);
                                if (newMinutes != null) {
                                  ref.read(editItemProvider.notifier).updateField(
                                        MapEntry(e.key, Duration(minutes: newMinutes).inMilliseconds * 10000),
                                      );
                                } else {
                                  controller.text = valueInMinutes;
                                }
                              },
                            );
                          }),
                        Map<EditorLockedFields, bool> _ => Builder(builder: (context) {
                            final map = e.value as Map<EditorLockedFields, bool>;
                            return Card(
                              child: InkWell(
                                onTap: () => setState(() => expandedKeys = expandedKeys.toggle(e.key)),
                                child: Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(keyLabel, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                                      const SizedBox(height: 6),
                                      Text(context.localized.editLockedFieldsDesc),
                                      const SizedBox(height: 6),
                                      Column(
                                        children: map.entries
                                            .map((values) => LookTile.toggle(
                                                  title: Text(values.key.value),
                                                  value: !values.value,
                                                  onTap: () {
                                                    final newEntries = map;
                                                    newEntries.update(values.key, (value) => !value);
                                                    final newValues = newEntries.entries
                                                        .where((element) => element.value == true)
                                                        .map((e) => e.key.value);
                                                    ref
                                                        .read(editItemProvider.notifier)
                                                        .updateField(MapEntry(e.key, newValues.toList()));
                                                  },
                                                ))
                                            .toList(),
                                      )
                                    ],
                                  ),
                                ),
                              ),
                            );
                          }),
                        String value => Builder(builder: (context) {
                            final controller = _field(e.key, value);
                            return FocusedOutlinedTextField(
                              label: keyLabel,
                              maxLines: e.key == "Overview" ? 5 : 1,
                              controller: controller,
                              onFocus: (focused) => currentEditingKey = focused ? e.key : null,
                              onSubmitted: (value) =>
                                  ref.read(editItemProvider.notifier).updateField(MapEntry(e.key, value)),
                              onChanged: (value) {
                                currentEditingKey = e.key;
                                return ref.read(editItemProvider.notifier).updateField(MapEntry(e.key, value));
                              },
                            );
                          }),
                        _ => Text(context.localized.editFieldUnsupported('${e.value.runtimeType}', '${e.value}')),
                      },
                    );
                  },
                )
              else
                const Padding(
                  padding: EdgeInsets.all(8.0),
                  child: Center(
                    child: LookSpinner(),
                  ),
                ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ],
    );
  }
}

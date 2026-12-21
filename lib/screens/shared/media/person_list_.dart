import 'package:chudder/models/items/item_shared_models.dart';
import 'package:chudder/routes/page_transition.dart';
import 'package:chudder/screens/details_screens/details_screens.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class PersonList extends ConsumerWidget {
  final String label;
  final List<Person> people;
  final ValueChanged<Person>? onPersonTap;
  const PersonList({required this.label, required this.people, this.onPersonTap, super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 16,
      runSpacing: 16,
      children: [
        Text(
          label,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        ...people
            .map((person) => LookButton(
              role: LookRole.plain,
              onTap: onPersonTap != null ? () => onPersonTap?.call(person) : () => openPersonDetailPage(context, person),
              child: Text(person.name),
            ))
            
      ],
    );
  }

  void openPersonDetailPage(BuildContext context, Person person) {
    Navigator.of(context).push(AppPageRoute(
      builder: (context) => PersonDetailScreen(person: person),
    ));
  }
}

//Languages spoken: checkboxes over constants/languages.dart.
//
//This one is not decoration - it is a FILTER, and the intro line says so
//before anything is ticked. Somebody who leaves it empty is saying nothing
//about themselves; somebody who ticks only Greek is narrowing who they see.
//
//Stores canonical English strings (users.languages_spoken), translated for
//display through catalogueLabel - so a Greek user ticking «Αγγλικά» and an
//English user ticking "English" store the same value and match each other.
//
//Pops with the picked list, or null if the user backed out.

import 'package:flutter/material.dart';
import 'package:foitifinder/pages/profile_pages/shared/profile_field_chain.dart';
import 'package:foitifinder/constants/languages.dart';
import 'package:foitifinder/l10n/app_localizations.dart';
import 'package:foitifinder/l10n/catalogue_labels.dart';
import 'package:foitifinder/widgets/nav_row.dart';
import 'package:foitifinder/widgets/polish.dart';
import 'package:foitifinder/widgets/primary_button.dart';

class LanguagesPage extends StatefulWidget {
  final List<String> initialSelected;
  //The line above the list. Two callers, two meanings: on the profile side it
  //is "languages I speak", in date preferences it is "languages they must
  //speak". Same list, same storage shape, so the same page - only the sentence
  //at the top changes. Defaults to the profile wording.
  final String? intro;

  /// Non-null while this page is one step of a chain through the profile
  /// questions: the button reads Next instead of Save, and pressing it is
  /// what tells the chain to move on. Null for an ordinary single edit from
  /// the profile page, where Save is exactly what the button does.
  final ProfileFieldChain? chain;

  const LanguagesPage({
    super.key,
    this.initialSelected = const [],
    this.intro,
    this.chain,
  });

  @override
  State<LanguagesPage> createState() => _LanguagesPageState();
}

class _LanguagesPageState extends State<LanguagesPage> {
  AppLocalizations get text => AppLocalizations.of(context)!;

  late final Set<String> _selected;

  @override
  void initState() {
    super.initState();
    //copied, not aliased: backing out must leave the caller's list untouched
    _selected = {...widget.initialSelected};
  }

  void _toggle(String language) {
    setState(() {
      if (!_selected.remove(language)) _selected.add(language);
    });
  }

  //catalogue order, not tap order, so the saved list is stable and two users
  //with the same languages store them identically
  List<String> get _result =>
      kLanguages.where(_selected.contains).toList(growable: false);

  @override
  Widget build(BuildContext context) {
    return GlassScaffold(
      appBar: PageAppBar(title: text.languagesSpoken),
      body: GlassScroll(
        slivers: [
          SliverStagger(
            padding: const EdgeInsets.only(top: 16),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: Text(
                  widget.intro ?? text.languagesIntro,
                  style: mutedText(context),
                ),
              ),
              CardGroup(
                children: [
                  for (final language in kLanguages)
                    CheckboxListTile(
                      value: _selected.contains(language),
                      title: Text(catalogueLabel(text, language)),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                      dense: true,
                      visualDensity: const VisualDensity(
                        horizontal: -4,
                        vertical: -4,
                      ),
                      controlAffinity: ListTileControlAffinity.leading,
                      onChanged: (_) => _toggle(language),
                    ),
                ],
              ),
            ],
          ),
        ],
      ),
      bottomBar: PrimaryButton(
        label: widget.chain == null ? text.save : text.next,
        onPressed: () {
          //IN A CHAIN THE ANSWER IS HANDED OVER, not popped with: the chain
          //replaces this page with the next question so the list never shows
          //in between. See ProfileFieldChain.
          final chain = widget.chain;
          if (chain != null) {
            chain.next(context, _result);
          } else {
            Navigator.pop(context, _result);
          }
        },
      ),
    );
  }
}

//The Education category: university, major, and whether they are still studying.
//
//The university is NOT editable. It is derived from the email address the
//account was verified with, which is the whole point of gating signup on
//university domains - a typed-in university would be worth nothing, while a
//derived one is as trustworthy as the email verification behind it.
//
//DISPLAY ONLY here: when this reaches the backend, the server must derive the
//university from the verified token's email itself and ignore anything the
//client sends for it. Otherwise the guarantee evaporates.
//
//Pops with a Map<String, dynamic> of the editable fields.

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:foitifinder/pages/profile_pages/shared/profile_field_chain.dart';
import 'package:foitifinder/constants/university_domains.dart';
import 'package:foitifinder/l10n/app_localizations.dart';
import 'package:foitifinder/widgets/polish.dart';
import 'package:foitifinder/widgets/primary_button.dart';

class EducationPage extends StatefulWidget {
  final String? initialMajor;
  final bool? initialIsCurrentlyStudying;

  /// Non-null while this page is one step of a chain through the profile
  /// questions: the button reads Next instead of Save, and pressing it is
  /// what tells the chain to move on. Null for an ordinary single edit from
  /// the profile page, where Save is exactly what the button does.
  final ProfileFieldChain? chain;

  const EducationPage({
    super.key,
    this.initialMajor,
    this.initialIsCurrentlyStudying,
    this.chain,
  });

  @override
  State<EducationPage> createState() => _EducationPageState();
}

class _EducationPageState extends State<EducationPage> {
  AppLocalizations get text => AppLocalizations.of(context)!;

  late final TextEditingController _majorController;
  late bool _isCurrentlyStudying;

  @override
  void initState() {
    super.initState();
    _majorController = TextEditingController(text: widget.initialMajor ?? '');
    _isCurrentlyStudying = widget.initialIsCurrentlyStudying ?? false;
  }

  @override
  void dispose() {
    _majorController.dispose();
    super.dispose();
  }

  //null when the address isn't one we recognise - which shouldn't happen, since
  //signup rejects those, but an unknown domain must not crash the page
  String? get _university =>
      universityNameForEmail(FirebaseAuth.instance.currentUser?.email);

  Map<String, dynamic> get _result => {
    'major': _majorController.text.trim(),
    'is_currently_studying': _isCurrentlyStudying,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final university = _university;

    return GestureDetector(
      onTap: () => FocusScope.of(context).unfocus(),
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, result) {
          if (didPop) return;
          Navigator.pop(context, _result);
        },
        child: GlassScaffold(
          appBar: PageAppBar(title: text.education),
          body: GlassScroll(
            slivers: [
              SliverStagger(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                children: [
                  Text(text.university, style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  //read-only on purpose: it comes from the verified email
                  InputDecorator(
                    decoration: const InputDecoration(
                      suffixIcon: Icon(Icons.verified_outlined),
                    ),
                    child: Text(
                      university ?? text.universityNotDetected,
                      style: theme.textTheme.bodyLarge,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(text.universityFromEmail, style: mutedText(context)),
                  const SizedBox(height: 24),

                  Text(text.major, style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  //free text rather than a picker: Greek universities between
                  //them run hundreds of programmes, and a wrong list is worse
                  //than none. An autocomplete can be layered on later without
                  //a schema change.
                  TextField(
                    controller: _majorController,
                    maxLength: 120,
                    textCapitalization: TextCapitalization.words,
                    decoration: InputDecoration(hintText: text.majorHint),
                  ),
                  const SizedBox(height: 8),

                  CheckboxListTile(
                    value: _isCurrentlyStudying,
                    title: Text(text.currentlyStudying),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    onChanged: (v) =>
                        setState(() => _isCurrentlyStudying = v ?? false),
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
        ),
      ),
    );
  }
}

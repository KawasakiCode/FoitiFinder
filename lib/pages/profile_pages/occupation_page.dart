//The Occupation category: job and volunteering.
//
//Two free-text fields, both optional. Students often have neither, so nothing
//here is required and an empty page is a valid answer.
//
//Pops with a Map<String, dynamic> of the two fields.

import 'package:flutter/material.dart';
import 'package:foitifinder/pages/profile_pages/shared/profile_field_chain.dart';
import 'package:foitifinder/l10n/app_localizations.dart';
import 'package:foitifinder/widgets/polish.dart';
import 'package:foitifinder/widgets/primary_button.dart';

class OccupationPage extends StatefulWidget {
  final String? initialJob;
  final String? initialVolunteering;

  /// Non-null while this page is one step of a chain through the profile
  /// questions: the button reads Next instead of Save, and pressing it is
  /// what tells the chain to move on. Null for an ordinary single edit from
  /// the profile page, where Save is exactly what the button does.
  final ProfileFieldChain? chain;

  const OccupationPage({
    super.key,
    this.initialJob,
    this.initialVolunteering,
    this.chain,
  });

  @override
  State<OccupationPage> createState() => _OccupationPageState();
}

class _OccupationPageState extends State<OccupationPage> {
  AppLocalizations get text => AppLocalizations.of(context)!;

  late final TextEditingController _jobController;
  late final TextEditingController _volunteeringController;

  @override
  void initState() {
    super.initState();
    _jobController = TextEditingController(text: widget.initialJob ?? '');
    _volunteeringController = TextEditingController(
      text: widget.initialVolunteering ?? '',
    );
  }

  @override
  void dispose() {
    _jobController.dispose();
    _volunteeringController.dispose();
    super.dispose();
  }

  Map<String, dynamic> get _result => {
    'job': _jobController.text.trim(),
    'volunteering': _volunteeringController.text.trim(),
  };

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => FocusScope.of(context).unfocus(),
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, result) {
          if (didPop) return;
          Navigator.pop(context, _result);
        },
        child: GlassScaffold(
          appBar: PageAppBar(title: text.occupation),
          body: GlassScroll(
            slivers: [
              SliverStagger(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                children: [
                  Text(text.occupationAllOptional, style: mutedText(context)),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _jobController,
                    maxLength: 120,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: InputDecoration(
                      labelText: text.job,
                      hintText: text.jobHint,
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _volunteeringController,
                    maxLength: 120,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: InputDecoration(
                      labelText: text.volunteering,
                      hintText: text.volunteeringHint,
                    ),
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

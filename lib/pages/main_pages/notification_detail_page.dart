//What a notification says when there is no match behind it to open.
//
//THE BUG THIS COMES FROM. Tapping a report notification marked it read and
//then returned, because the tap handler's only next step was opening a match
//and a report has no match. So the row faded slightly and nothing else
//happened - which reads as a broken link, not as "there is nothing more here".
//
//AND THERE IS MORE HERE, which is the real point. A notification row is two
//short lines in a list; what somebody wants after filing a report is who
//reads it, whether the person they reported can tell, and what they will be
//told later. None of that fits on a ListTile, and all of it is worth saying
//once properly rather than hinting at in forty characters.
//
//A DUMB PAGE, ON PURPOSE: it is handed a title, a body and a timestamp and
//renders them. Deciding which notification kinds have something longer to say
//belongs with the list that knows about kinds, not here.

import 'package:flutter/material.dart';
import 'package:foitifinder/l10n/app_localizations.dart';
import 'package:foitifinder/widgets/polish.dart';

class NotificationDetailPage extends StatelessWidget {
  const NotificationDetailPage({
    super.key,
    required this.title,
    required this.detail,
    required this.when,
    this.icon = Icons.shield_outlined,
  });

  final String title;

  /// The long form. Blank lines separate paragraphs.
  final String detail;

  /// Already formatted ("2 hours ago"), so the one place that knows how to
  /// say it stays the one place that says it.
  final String when;

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final text = AppLocalizations.of(context)!;
    final theme = Theme.of(context);

    return GlassScaffold(
      appBar: PageAppBar(title: text.notifications),
      body: GlassScroll(
        slivers: [
          SliverStagger(
            padding: EdgeInsets.zero,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    //THE SAME MARK THE ROW CARRIED, so the page is visibly the
                    //thing that was tapped rather than a screen that merely
                    //appeared after a tap.
                    DecoratedBox(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: theme.colorScheme.surfaceContainerHighest,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Icon(
                          icon,
                          size: 28,
                          color: theme.colorScheme.onSurface.withValues(
                            alpha: 0.6,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(title, style: theme.textTheme.headlineSmall),
                    const SizedBox(height: 4),
                    Text(when, style: mutedText(context)),
                    const SizedBox(height: 20),
                    //PARAGRAPHS, NOT ONE BLOCK. This text explains a process
                    //somebody is anxious about; run together it is a wall
                    //nobody reads to the end of, and the end is where the
                    //sentence about being in danger lives.
                    for (final paragraph in detail.split('\n\n'))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: Text(
                          paragraph,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            height: 1.5,
                          ),
                        ),
                      ),
                    const SizedBox(height: 16),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

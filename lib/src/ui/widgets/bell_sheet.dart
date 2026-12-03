import 'package:flutter/material.dart';

import '../../data/upload_notifier.dart';

/// The bell icon for a level, as YouTube draws it on the Subscribed pill.
IconData bellIcon(BellLevel level) => switch (level) {
  BellLevel.all => Icons.notifications_active,
  BellLevel.personalized => Icons.notifications_none,
  BellLevel.none => Icons.notifications_off_outlined,
};

/// What the sheet under a Subscribed pill chose.
sealed class BellChoice {}

class BellSet extends BellChoice {
  BellSet(this.level);
  final BellLevel level;
}

class BellUnsubscribe extends BellChoice {}

/// YouTube's sheet: All, Personalized, None, Unsubscribe.
Future<BellChoice?> showBellSheet(BuildContext context, BellLevel current) {
  return showModalBottomSheet<BellChoice>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    builder: (sheet) {
      Widget option(BellLevel level, String title) => ListTile(
        leading: Icon(bellIcon(level)),
        title: Text(title),
        trailing: level == current ? const Icon(Icons.check) : null,
        onTap: () => Navigator.pop(sheet, BellSet(level)),
      );
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Notifications',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
                ),
              ),
            ),
            option(BellLevel.all, 'All'),
            option(BellLevel.personalized, 'Personalized'),
            option(BellLevel.none, 'None'),
            ListTile(
              leading: const Icon(Icons.person_remove_outlined),
              title: const Text('Unsubscribe'),
              onTap: () => Navigator.pop(sheet, BellUnsubscribe()),
            ),
          ],
        ),
      );
    },
  );
}

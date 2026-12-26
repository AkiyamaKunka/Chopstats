// Body's Log sheet, found by its title and the day in its date row: the
// title names no day.
import 'package:calorie_tracker/ui/widgets/grouped.dart' show GroupedSheet;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// [day] in the date row of the Log sheet titled [title] ('Log weight',
/// 'Edit entry').
Finder bodySheet(String title, String day) => find.descendant(
      of: find.ancestor(
          of: find.text(title), matching: find.byType(GroupedSheet)),
      matching: find.descendant(
          of: find.byKey(const Key('bodySheetDateRow')),
          matching: find.text(day)),
    );

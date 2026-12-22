/// Photos under the day each was taken, three to a row.
library;

import 'package:flutter/material.dart';

import '../../core/coerce.dart' show isoDate;
import '../screens/day_detail_screen.dart' show dayTitle;
import '../theme/tokens.dart';
import 'headings.dart';

/// One list of rows for all days, a day's name being a row too, and not one
/// grid for each day: a sliver builds its first child even when it is far
/// below the screen, so with a grid for each day the first photo of every
/// day would be read at once.
class SliverPhotoDays extends StatelessWidget {
  const SliverPhotoDays(
      {super.key,
      required this.takenAt,
      required this.now,
      required this.photo});

  /// When each photo was taken, in the order they are shown. Photos of one
  /// day stand together when they follow one another.
  final List<DateTime> takenAt;

  /// Today's photos stand under Today, and those of another year under a day
  /// that has its year: the photos can go back past more than one New Year.
  final DateTime now;

  /// The photo at an index of [takenAt], for a square box.
  final IndexedWidgetBuilder photo;

  static const int _columns = 3;
  static const double _gap = AppSpace.s4;

  /// The rows from the top: a day's name, or the indexes of up to three
  /// photos of it.
  List<({String? day, List<int> photos})> _rows() {
    final rows = <({String? day, List<int> photos})>[];
    String? day;
    for (final (i, taken) in takenAt.indexed) {
      final on = isoDate(taken.toLocal());
      if (on != day) {
        day = on;
        rows
          ..add((day: on, photos: const []))
          ..add((day: null, photos: [i]));
      } else if (rows.last.photos.length == _columns) {
        rows.add((day: null, photos: [i]));
      } else {
        rows.last.photos.add(i);
      }
    }
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows();
    return SliverList.builder(
      itemCount: rows.length,
      itemBuilder: (context, i) {
        final (:day, :photos) = rows[i];
        if (day != null) return _day(context, day, first: i == 0);
        return Padding(
          padding: EdgeInsets.only(top: rows[i - 1].day == null ? _gap : 0),
          child: Row(
            children: [
              for (var column = 0; column < _columns; column++) ...[
                if (column > 0) const SizedBox(width: _gap),
                Expanded(
                  child: column < photos.length
                      ? AspectRatio(
                          aspectRatio: 1,
                          child: photo(context, photos[column]),
                        )
                      : const SizedBox.shrink(),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _day(BuildContext context, String day, {required bool first}) =>
      Padding(
        key: Key('photoDay-$day'),
        padding: EdgeInsets.fromLTRB(AppSpace.s4, first ? 0 : AppSpace.s16,
            AppSpace.s4, AppSpace.headerToCells),
        child: Semantics(
          header: true,
          headingLevel: sectionHeadingLevel,
          container: true,
          child: Text(
            dayTitle(context, day, now),
            style: Theme.of(context)
                .textTheme
                .titleSmall
                ?.copyWith(color: context.colors.secondaryLabel),
          ),
        ),
      );
}

/// Photos under the day each was taken, three to a row.
library;

import 'dart:math' show min;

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
  /// day stand together when they follow one another, or all but ([_days]).
  final List<DateTime> takenAt;

  /// Today's photos stand under Today, and those of another year under a day
  /// that has its year: the photos can go back past more than one New Year.
  final DateTime now;

  /// The photo at an index of [takenAt], for a square box.
  final IndexedWidgetBuilder photo;

  static const int _columns = 3;
  static const double _gap = AppSpace.s4;

  /// How many photos of other days a day goes on over ([_days]).
  static const int _strays = 6;

  /// The day each photo stands under: its own, but for a few between photos
  /// of one day, which stand with those. Android lists a photo by the day it
  /// joined the phone, and one that was copied or sent there can be years
  /// older than the photos around it: today's stood under Today, then under
  /// that day of another year, then under Today once more.
  List<String> _days() {
    final days = [for (final taken in takenAt) isoDate(taken.toLocal())];
    for (var i = 1; i < days.length; i++) {
      final day = days[i - 1];
      if (days[i] == day) continue;
      final again = days.lastIndexOf(day, min(i + _strays, days.length - 1));
      if (again > i) days.fillRange(i, again, day);
    }
    return days;
  }

  /// The rows from the top: a day's name, or the indexes of up to three
  /// photos of it.
  List<({String? day, List<int> photos})> _rows() {
    final rows = <({String? day, List<int> photos})>[];
    final days = _days();
    String? day;
    for (final (i, on) in days.indexed) {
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

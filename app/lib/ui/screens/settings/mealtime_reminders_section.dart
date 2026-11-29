/// SPIKE BUILD ONLY (2026-11-29; an internal TestFlight build, never merged):
/// Settings' "Mealtime reminders (test)" group, right after Photos, on
/// iPhone. On/off (off by default), the two times (13:30 and 20:00 by
/// default) and a test card a minute from now
/// (services/report/mealtime_reminders.dart).
library;

import 'package:flutter/material.dart';

import '../../../services/report/mealtime_reminders.dart';
import '../../app_formats.dart';
import '../../l10n.dart';
import '../../widgets/grouped.dart';
import '../../widgets/pickers.dart';

class MealtimeRemindersSection extends StatefulWidget {
  const MealtimeRemindersSection({super.key, required this.reminders});

  final MealtimeReminders reminders;

  @override
  State<MealtimeRemindersSection> createState() =>
      _MealtimeRemindersSectionState();
}

class _MealtimeRemindersSectionState extends State<MealtimeRemindersSection> {
  MealtimeSettings? _s;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    MealtimeSettings s;
    try {
      s = await widget.reminders.settings();
    } catch (_) {
      s = const MealtimeSettings(on: false, times: mealtimeDefaultTimes);
    }
    if (mounted) setState(() => _s = s);
  }

  Future<void> _save(MealtimeSettings s) async {
    setState(() => _s = s);
    await widget.reminders.update(s);
  }

  Future<void> _pick(int slot) async {
    final s = _s;
    if (s == null) return;
    final t = parseMealtime(s.times[slot]) ??
        parseMealtime(mealtimeDefaultTimes[slot])!;
    final picked = await showAppTimePicker(
        context: context, initialTime: TimeOfDay(hour: t.hour, minute: t.minute));
    if (picked == null || !mounted) return;
    final times = [...s.times];
    times[slot] = '${picked.hour.toString().padLeft(2, '0')}:'
        '${picked.minute.toString().padLeft(2, '0')}';
    await _save(s.copyWith(times: times));
  }

  Future<void> _test() async {
    final messenger = ScaffoldMessenger.of(context);
    final l = context.l10n;
    final when = await widget.reminders.sendTest();
    if (!mounted) return;
    messenger.showSnackBar(SnackBar(
        key: const Key('mealtimeTestSent'),
        content: Text(l.reminderTestSent(
            AppFormats.time(context, TimeOfDay.fromDateTime(when))))));
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    if (s == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final l = context.l10n;
    return GroupedSection(
      key: const Key('mealtimeSection'),
      header: l.reminderSectionTitle,
      footer: l.reminderSectionFooter,
      children: [
        GroupedToggleRow(
          switchKey: const Key('mealtimeToggle'),
          icon: Icons.alarm,
          iconColor: theme.colorScheme.primary,
          title: l.reminderToggle,
          value: s.on,
          onChanged: (v) => _save(s.copyWith(on: v)),
        ),
        for (final (slot, title) in [l.reminderTime1, l.reminderTime2].indexed)
          GroupedRow(
            key: Key('mealtimeTime$slot'),
            icon: Icons.schedule,
            iconColor: theme.colorScheme.primary,
            title: title,
            value: AppFormats.hm(context, s.times[slot]),
            onTap: () => _pick(slot),
          ),
        GroupedRow(
          key: const Key('mealtimeTestRow'),
          icon: Icons.notifications_active_outlined,
          iconColor: theme.colorScheme.secondary,
          title: l.reminderSendTest,
          showChevron: false,
          onTap: _test,
        ),
      ],
    );
  }
}

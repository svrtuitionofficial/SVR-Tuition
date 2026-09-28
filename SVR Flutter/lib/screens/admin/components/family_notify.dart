/// Prefilled family alerts (Student 360, attendance insights, fee defaulters). Pure text and targets: the
/// screens hand the result to `showAnnounceSheet`, where the sender can still edit every word.
library;

import 'package:flutter/material.dart';

import '../../../lib/announcements.dart' show announceMessageMax, announceTargetsMax, announceTitleMax;
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';

class FamilyAlert {
  final String title;
  final String message;

  /// Notification type (inbox category + push channel).
  final String type;

  /// Where the parent's notification opens.
  final String? link;
  const FamilyAlert({required this.title, required this.message, this.type = 'announcement', this.link});
}

/// One `family:<studentId>` target (student + linked parents) per student, de-duplicated, at most what one
/// send accepts.
List<String> familyRecipients(Iterable<String> studentIds) => [
  for (final id in {...studentIds}.where((id) => id.isNotEmpty).take(announceTargetsMax)) 'family:$id',
];

/// "Arun's family" for one named student, "4 families" otherwise.
String familiesLabel(int count, {String? name}) {
  final n = (name ?? '').trim();
  if (count == 1 && n.isNotEmpty) return "$n's family";
  return '$count ${count == 1 ? 'family' : 'families'}';
}

String _fit(String s, int max) => s.length <= max ? s : '${s.substring(0, max - 1).trimRight()}…';

String _ward(String? name) => (name ?? '').trim().isEmpty ? 'your ward' : name!.trim();

FamilyAlert _alert(String title, String message, {String type = 'announcement', String? link}) =>
    FamilyAlert(title: _fit(title, announceTitleMax), message: _fit(message, announceMessageMax), type: type, link: link);

/// Attendance below the centre's bar. Without [name] the text suits a whole list of families.
FamilyAlert lowAttendanceAlert({String? name, required String month, int? percent, int? attended, int? total, int? threshold}) {
  final who = _ward(name);
  final figure = percent == null
      ? 'is below ${threshold ?? 75}%'
      : 'is $percent%${attended != null && total != null && total > 0 ? ' ($attended of $total classes)' : ''}';
  return _alert(
    'Low attendance in $month',
    'Dear Parent, the attendance of $who for $month $figure. Regular attendance is needed to keep up with the lessons. '
        'Please make sure $who attends every class, and tell us if there is any difficulty. - SVR Tuition',
    type: 'class',
    link: '/parent/attendance',
  );
}

/// Repeated late arrivals.
FamilyAlert lateArrivalAlert({String? name, required String month, int? times}) {
  final who = _ward(name);
  final count = times == null ? '3 or more times' : '$times time${times == 1 ? '' : 's'}';
  return _alert(
    'Late to class in $month',
    'Dear Parent, $who has come late to class $count in $month. Lessons start on time, so late arrival means missed teaching. '
        'Please help $who reach the centre before the class starts. - SVR Tuition',
    type: 'class',
    link: '/parent/attendance',
  );
}

/// Fees pending. [months] ("Aug 2026, Sep 2026") and [total] ("₹2,000") are left out for a whole list.
FamilyAlert feesDueAlert({String? name, String? months, String? total}) {
  final who = _ward(name);
  final detail = (months ?? '').isEmpty ? ' is pending' : ' is pending for: $months${(total ?? '').isEmpty ? '' : ' (Total: $total)'}';
  return _alert(
    'Tuition fee pending',
    'Dear Parent, the SVR Tuition fee for $who$detail. Please pay from the SVR Tuition app (Fee Status > Pay) or at the centre. '
        'If you have already paid, share the payment details in the app. Thank you!',
    type: 'payment',
    link: '/parent/payments',
  );
}

/// One reason the sender can pick before the composer opens. A null [alert] is a blank message.
class FamilyAlertOption {
  final String label;
  final String detail;
  final IconData icon;
  final FamilyAlert? alert;
  const FamilyAlertOption({required this.label, required this.detail, required this.icon, this.alert});
}

/// "What is this about?" list shown in a sheet; pops the sheet with the picked option's index.
class FamilyAlertPicker extends StatelessWidget {
  final List<FamilyAlertOption> options;
  final ValueChanged<int> onPick;
  const FamilyAlertPicker({super.key, required this.options, required this.onPick});

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: Spacing.sm,
    children: [
      for (var i = 0; i < options.length; i++)
        ListRow(
          key: ValueKey(options[i].label),
          title: options[i].label,
          subtitle: options[i].detail,
          left: Icon(options[i].icon, size: 20, color: Palette.blue[600]),
          onTap: () => onPick(i),
        ),
    ],
  );
}

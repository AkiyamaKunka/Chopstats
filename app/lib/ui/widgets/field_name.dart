/// The name of a text field that has only a hint, for a screen reader.
library;

import 'package:flutter/material.dart';

/// [field], which keeps its name once something is typed into it.
///
/// A hint is read as the field's name while the field is empty, and goes with
/// the first letter: from then on the field said its text and nothing of what
/// it is for. It is called [name] then, or what its hint said. A field with a
/// label is left as it is: the label stays.
class FieldName extends StatelessWidget {
  const FieldName({super.key, this.name, required this.field});

  final String? name;
  final TextField field;

  @override
  Widget build(BuildContext context) {
    final decoration = field.decoration;
    final said = name ?? decoration?.hintText;
    final typed = field.controller;
    if (typed == null || said == null) return field;
    // The same widgets with a label as without: the label goes and comes with
    // the text size, and the field keeps its focus.
    final labelled = decoration?.labelText != null || decoration?.label != null;
    return ListenableBuilder(
      listenable: typed,
      builder: (_, field) => Semantics(
          label: labelled || typed.text.isEmpty ? null : said, child: field),
      child: field,
    );
  }
}

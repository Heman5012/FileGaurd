import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

class Activity {
  Activity(this.time, this.text);
  final DateTime time;
  final String text;
}

/// Activity log kept on this phone only.
class HistoryService {
  Future<File> _file() async {
    final base = await getApplicationDocumentsDirectory();
    return File('${base.path}/history.jsonl');
  }

  Future<void> add(String text) async {
    final line = jsonEncode(
        {'time': DateTime.now().toIso8601String(), 'text': text});
    await (await _file())
        .writeAsString('$line\n', mode: FileMode.append, flush: true);
  }

  Future<List<Activity>> read() async {
    final file = await _file();
    if (!await file.exists()) return [];
    final items = <Activity>[];
    for (final line in await file.readAsLines()) {
      try {
        final map = jsonDecode(line) as Map<String, dynamic>;
        items.add(Activity(
            DateTime.parse(map['time'] as String), map['text'] as String));
      } on FormatException {
        // Skip a line that was only partly written.
      }
    }
    return items.reversed.toList();
  }
}

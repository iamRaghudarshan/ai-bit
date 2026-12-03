// Can live chat be read without an account?
//
// The watch page's `next` response carries a liveChatRenderer whose
// continuation opens the chat; `live_chat/get_live_chat` then returns the
// messages and the next continuation with how long to wait before asking.
//
//   dart run tool/check_live_chat.dart [liveVideoId]
import 'dart:io';

import 'package:ai_bit/src/data/live_chat_client.dart';

Future<void> main(List<String> args) async {
  final id = args.isEmpty ? 'jfKfPfyJRdk' : args.first;
  final client = LiveChatClient();
  final start = await client.open(id);
  if (start == null) {
    stdout.writeln('no live chat for $id');
    exit(1);
  }
  stdout.writeln('chat opened');
  var token = start;
  var total = 0;
  for (var round = 0; round < 3; round++) {
    final page = await client.fetch(token);
    total += page.messages.length;
    stdout.writeln(
      'round $round: ${page.messages.length} messages, wait ${page.waitMs} ms',
    );
    for (final m in page.messages.take(4)) {
      stdout.writeln('   ${m.author}: ${m.text}');
    }
    if (page.continuation == null) break;
    token = page.continuation!;
    await Future<void>.delayed(Duration(milliseconds: page.waitMs.clamp(1000, 6000)));
  }
  stdout.writeln('total $total');
  client.close();
}

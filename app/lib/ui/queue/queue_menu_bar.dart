import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/platform/queue_menu.dart';
import 'package:material_ui/material_ui.dart';

enum QueueCommand { play, moveUp, moveDown, remove }

/// 對佇列裡選到的那首能做什麼。
class QueueCommands {
  const QueueCommands({
    required this.canMoveUp,
    required this.canMoveDown,
    required this.run,
  });

  final bool canMoveUp;
  final bool canMoveDown;
  final void Function(QueueCommand command) run;

  @override
  bool operator ==(Object other) =>
      other is QueueCommands &&
      other.canMoveUp == canMoveUp &&
      other.canMoveDown == canMoveDown &&
      other.run == run;

  @override
  int get hashCode => Object.hash(canMoveUp, canMoveDown, run);
}

/// 畫面上的佇列（`UpNext`）說它選到的那首能做什麼；沒有選到是 null。右側面板與
/// 播放頁的佇列可能同時在，最後有選取的那個算數。
final queueCommandsProvider =
    NotifierProvider<QueueCommandsHolder, QueueCommands?>(
      QueueCommandsHolder.new,
    );

class QueueCommandsHolder extends Notifier<QueueCommands?> {
  Object? _owner;

  @override
  QueueCommands? build() => null;

  void offer(Object owner, QueueCommands? commands) {
    if (commands == null) return leave(owner);
    _owner = owner;
    if (state != commands) state = commands;
  }

  void leave(Object owner) {
    if (!ref.mounted || !identical(_owner, owner)) return;
    _owner = null;
    state = null;
  }
}

/// macOS 選單列的「佇列」：列出佇列的鍵。沒有選到歌時每一項都是灰的。
class QueueMenuBar extends ConsumerStatefulWidget {
  const QueueMenuBar({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<QueueMenuBar> createState() => _QueueMenuBarState();
}

class _QueueMenuBarState extends ConsumerState<QueueMenuBar> {
  @override
  void initState() {
    super.initState();
    QueueMenu.listen(
      (id) =>
          ref.read(queueCommandsProvider)?.run(QueueCommand.values.byName(id)),
    );
    ref.listenManual(queueCommandsProvider, (_, _) => _send());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _send();
  }

  void _send() {
    final t = Translations.of(context).queue;
    final now = ref.read(queueCommandsProvider);
    QueueMenuItem item(
      QueueCommand command,
      String title,
      String key, {
      bool option = false,
      bool enabled = true,
    }) => (
      id: command.name,
      title: title,
      key: key,
      option: option,
      enabled: now != null && enabled,
    );
    unawaited(
      QueueMenu.set(t.menuBar, [
        item(QueueCommand.play, t.playFromHere, QueueMenu.enter),
        item(
          QueueCommand.moveUp,
          t.moveUp,
          QueueMenu.up,
          option: true,
          enabled: now?.canMoveUp ?? false,
        ),
        item(
          QueueCommand.moveDown,
          t.moveDown,
          QueueMenu.down,
          option: true,
          enabled: now?.canMoveDown ?? false,
        ),
        item(QueueCommand.remove, t.remove, QueueMenu.delete),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

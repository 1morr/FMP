import 'dart:async';
import 'dart:math';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'operations.dart';
import 'stages.dart';
import 'world.dart';

/// 已知、先不擋的錯：`docs/ISSUES.md` 的編號與它違反的規則。只有 [World] 認得出
/// 是那個原因的才算（`Violation.issue`），同一條規則因為別的原因壞掉照樣紅。
/// 每一條在 `known_issues_test.dart` 有最短的重現；修好以後那裡會紅，提醒從這裡刪掉。
const knownIssues = {
  48: {Rule.prepared},
  49: {Rule.finishes},
  56: {Rule.prepared},
  endedThenBroke: {Rule.quiet},
  leftWhileSwitching: {Rule.quiet, Rule.honest},
  placeOfAnotherEntry: {Rule.samePosition},
  draggedBack: {Rule.samePosition},
  placeOfSameSong: {Rule.saved},
};

/// 做一步，再等 `wait`。
typedef Step = ({Operation operation, Duration wait});

/// 一種組合：在 [stage]、有或沒有網路，依序做 [steps]，最後都走同一段收尾
/// （`World.wrapUp`）。
class Scenario {
  Scenario(this.stage, this.steps, {required this.offline});

  final Stage stage;
  final bool offline;
  final List<Step> steps;

  /// 違反的規則，不含 [knownIssues] 的。遇到的已知問題加進 [hits]。
  List<Violation> run({bool supersededLoadsHang = false, Set<int>? hits}) {
    final found = <Violation>[];
    // 每一種自己一個 zone：漏接的錯誤算這一種的。
    runZonedGuarded(
      () => fakeAsync((async) {
        final w = World(async, supersededLoadsHang: supersededLoadsHang);
        try {
          if (offline && stage.beforeAsking) w.outside.networkUp = false;
          stage.enter(w);
          if (!stage.reached(w)) {
            throw StateError('走不到「${stage.name}」：${w.state}');
          }
          if (offline) w.outside.networkUp = false;
          for (final (:operation, :wait) in steps) {
            operation.run(w);
            w.run(wait);
          }
          w.wrapUp();
        } finally {
          found.addAll(w.violations);
          w.close();
        }
      }),
      (error, stack) =>
          found.add(Violation(Rule.finishes, '沒有漏接的錯誤', '$error\n$stack')),
    );
    return [
      for (final v in found)
        if (knownIssues[v.issue]?.contains(v.rule) ?? false)
          ...() {
            hits?.add(v.issue!);
            return const <Violation>[];
          }()
        else
          v,
    ];
  }

  /// 拿掉一步還是紅就拿掉，剩下最短的。
  Scenario shrink({bool supersededLoadsHang = false}) {
    for (var i = 0; i < steps.length; i++) {
      final shorter = Scenario(stage, [
        ...steps.take(i),
        ...steps.skip(i + 1),
      ], offline: offline);
      if (shorter.run(supersededLoadsHang: supersededLoadsHang).isNotEmpty) {
        return shorter.shrink(supersededLoadsHang: supersededLoadsHang);
      }
    }
    return this;
  }

  @override
  String toString() => [
    '在「${stage.name}」${offline ? '、沒有網路' : ''}',
    for (final (:operation, :wait) in steps)
      '做「${operation.name}」${_after(wait)}',
    '收尾（網路回來、按播放、重開）',
  ].join(' → ');

  static String _after(Duration wait) =>
      wait == Duration.zero ? '馬上接著' : '等 ${wait.inMilliseconds} 毫秒';
}

/// 兩步之間隔多久：緊接著、在取得網址或載入的半路、等它安定下來。
const waits = [
  Duration.zero,
  Duration(milliseconds: 250),
  Duration(seconds: 4),
];

/// 跑 [scenarios]，紅的時候每條規則只印最短的一種，另外說有幾種。[owns] 給了時，
/// 縮到最短之後它說不是的只印出來、不算紅：不含那些操作就會發生的錯，由別批負責。
({int count, Set<int> hits}) runAll(
  Iterable<Scenario> scenarios, {
  bool supersededLoadsHang = false,
  String Function(Scenario)? replay,
  bool Function(Scenario shortest)? owns,
}) {
  final hits = <int>{};
  final red = <Rule, List<(Scenario, Violation)>>{};
  var count = 0;
  for (final scenario in scenarios) {
    count++;
    final found = scenario.run(
      supersededLoadsHang: supersededLoadsHang,
      hits: hits,
    );
    if (found.isEmpty) continue;
    if (owns != null) {
      final shortest = scenario.shrink(
        supersededLoadsHang: supersededLoadsHang,
      );
      if (!owns(shortest)) {
        // ignore: avoid_print -- 別的操作自己就會紅的，留下重現。
        print('不是這一批的錯：$shortest\n${found.first}');
        continue;
      }
    }
    red.putIfAbsent(found.first.rule, () => []).add((scenario, found.first));
  }
  if (red.isNotEmpty) {
    final report = StringBuffer();
    for (final cases in red.values) {
      cases.sort((a, b) => a.$1.steps.length.compareTo(b.$1.steps.length));
      final (scenario, _) = cases.first;
      final shortest = scenario.shrink(
        supersededLoadsHang: supersededLoadsHang,
      );
      final violation = shortest
          .run(supersededLoadsHang: supersededLoadsHang)
          .first;
      report.writeln('\n$shortest\n$violation');
      if (replay != null) report.writeln('  ${replay(scenario)}');
      report.writeln('  同一條規則共 ${cases.length} 種組合紅。');
    }
    fail(
      '$count 種組合裡有 ${red.values.fold(0, (n, c) => n + c.length)} 種紅：'
      '$report',
    );
  }
  return (count: count, hits: hits);
}

/// 照名字找，寫固定的重現用。
Scenario scenario(
  String stage,
  List<(String, Duration)> steps, {
  bool offline = false,
}) => Scenario(stages.singleWhere((s) => s.name == stage), [
  for (final (name, wait) in steps)
    (operation: operations.singleWhere((o) => o.name == name), wait: wait),
], offline: offline);

/// 每個階段、每個操作、有沒有網路。
Iterable<Scenario> oneStep() sync* {
  for (final stage in stages) {
    for (final offline in [false, true]) {
      for (final operation in operations) {
        yield Scenario(stage, [
          (operation: operation, wait: waits.last),
        ], offline: offline);
      }
    }
  }
}

/// 上面每一種再接一個會動到播放的操作。間隔輪流用三種。[part] 是第幾份，讓測試檔
/// 分開並行。
Iterable<Scenario> twoSteps(int part, {required int of}) sync* {
  final seconds = operations.where((o) => o.second).toList();
  for (final (s, stage) in stages.indexed) {
    if (s % of != part) continue;
    for (final offline in [false, true]) {
      for (final (i, first) in operations.indexed) {
        for (final (j, next) in seconds.indexed) {
          for (final wait
              in first == savingFails
                  ? waits
                  : [waits[(i + j + s) % waits.length]]) {
            yield Scenario(stage, [
              (operation: first, wait: wait),
              (operation: next, wait: waits.last),
            ], offline: offline);
            // 存檔還在失敗時就關掉。
            if (first == savingFails && next != restarts) {
              yield Scenario(stage, [
                (operation: first, wait: wait),
                (operation: next, wait: waits[1]),
                (operation: restarts, wait: waits.last),
              ], offline: offline);
            }
          }
        }
      }
    }
  }
}

/// 種子 [seed] 的那一條：12 步。
Scenario randomly(int seed, {List<Operation>? among}) {
  final random = Random(seed);
  T pick<T>(List<T> from) => from[random.nextInt(from.length)];
  return Scenario(pick(stages), [
    for (var i = 0; i < 12; i++)
      (operation: pick(among ?? operations), wait: pick(waits)),
  ], offline: random.nextBool());
}

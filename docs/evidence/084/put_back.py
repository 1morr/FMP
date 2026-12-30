#!/usr/bin/env python3
"""把票 074、075 打回的錯，與票 084 審查時漏抓的，逐個放回 app/lib、跑測試、還原，輸出寫進 put-back.txt。

在 app/ 裡跑：python3 ../docs/evidence/084/put_back.py [名字…]
"""

import pathlib
import re
import subprocess
import sys

PLAYBACK = 'lib/playback/playback.dart'
RESOLVER = 'lib/playback/stream_resolver.dart'
SAVER = 'lib/playback/queue_saver.dart'
STORE = 'lib/data/queue_store.dart'
QUEUE = 'lib/domain/queue.dart'
QUEUE_CONTROLLER = 'lib/playback/queue_controller.dart'
EXIT = 'lib/app/audio_backend_lifecycle.dart'
COMBINATIONS = [
    f'test/playback/combinations/{name}_test.dart'
    for name in ['one_step', 'two_steps_0', 'two_steps_1', 'two_steps_2', 'two_steps_3', 'random']
]
PERSISTENCE = ['test/playback/queue_persistence_test.dart']
EXISTING = [
    f'test/playback/{name}_test.dart'
    for name in ['waiting', 'playback', 'queue_controller', 'after_the_end']
]
EXIT_TEST = ['test/app/audio_backend_exit_test.dart']

# 名字: (說明, 測試, [(檔, 現在的, 放回去的)])
BUGS = {
    '075-1': ('遲到的網路檢查把已經在播的停掉、回到開頭', COMBINATIONS, [
        (PLAYBACK, 'if (up || !_isCurrent(generation) || _phase != _Phase.resolving) {',
         'if (up || !_isCurrent(generation)) {')]),
    '075-2': ('斷網點歌、馬上暫停，網路回來再播會跳下一首（連同第 33 條後來加的那層一起拿掉）',
              COMBINATIONS, [
        (PLAYBACK, '            _resolver.giveUpAsking(track);\n            return _putDown();',
         '            return _putDown();'),
        (PLAYBACK, '    if (state?.track case final track?) _resolver.giveUpAsking(track);\n', ''),
        (RESOLVER, 'if (!(await askAgain?.call() ?? joined)) rethrow;', 'rethrow;')]),
    '074-1': ('隨機時試聽、排到最前面、再關隨機，佇列從第一首重來', COMBINATIONS, [
        (QUEUE, 'if (pinned(current) && ahead) {', 'if (pinned(current) && ahead && false) {')]),
    '074-2': ('存檔失敗後緊接著改佇列，重開對不起來（失敗也當寫好）', COMBINATIONS, [
        (SAVER, '      _failed = true;\n', '      _failed = true;\n      _stored = next;\n')]),
    '074-3': ('換分 P 時存檔失敗，新進度寫到舊分 P', COMBINATIONS, [
        (SAVER, '      _failed = true;\n',
         '      _failed = true;\n'
         '      if (next.temporary != null && _stored?.temporary != null) {\n'
         '        _stored = SavedQueue(_stored!.queue, _stored!.position,\n'
         '            temporary: next.temporary);\n'
         '      }\n')]),
    '074-4': ('試聽中點佇列的歌分兩筆寫', COMBINATIONS, [
        (SAVER, '      temporary: temporary,\n    );\n    _schedule();',
         '      temporary: temporary,\n    );\n'
         '    final snapshot = _wanted;\n'
         '    _last = _last.then((_) {\n'
         '      final latest = _wanted;\n'
         '      _wanted = snapshot;\n'
         '      final writing = _flush();\n'
         '      _wanted = latest;\n'
         '      return writing;\n'
         '    });')]),
    '074-5': ('試聽的和要回去的是同一首，重開後下一首從還原的位置播', COMBINATIONS, [
        (PLAYBACK, '  Future<void> playFromStart(Track track) {\n    _resumeFrom = null;',
         '  Future<void> playFromStart(Track track) {')]),
    '074-6': ('寫入進行中跳回剛寫好的位置，最後一筆不存', COMBINATIONS, [
        (SAVER, '(_writing ?? _stored)?.position', '_stored?.position')]),
    '074-7': ('存檔失敗的同時暫停，那次的進度不補存', COMBINATIONS, [
        (SAVER, 'if (!identical(_wanted, next)) _schedule();', '')]),
    'review-1': ('進入等網路時沒停掉前一首的聲音', COMBINATIONS, [
        (PLAYBACK, '    _nextHanded = false;\n    _silence();\n    state = PlaybackState(',
         '    _nextHanded = false;\n    state = PlaybackState(')]),
    'review-2': ('換歌途中的暫停沒傳到播放器', COMBINATIONS, [
        (PLAYBACK, '        // 換到預載的那條時播放器會照舊在播。\n        _silence();\n', ''),
        (PLAYBACK, '      _publish();\n    }\n    await _backendOrNull?.pause();',
         '      _publish();\n    }\n    _silence();')]),
    'review-3': ('重開後點同一首從頭播，沒有接續', COMBINATIONS, [
        (QUEUE_CONTROLLER, '    return interrupted\n', '    return interrupted || true\n')]),
    'other-1': ('清讀不懂的試聽資料失敗，整個佇列被清空', PERSISTENCE, [
        (STORE, '      temporary = null;\n      stale = true;',
         '      temporary = null;\n      stale = true;\n      await _clearTemporary();')]),
    'other-2': ('存下的位置是負的或超出範圍也採用', PERSISTENCE, [
        (STORE, 'ms < 0 || ms > _maxPositionMs ? null : Duration(milliseconds: ms)',
         'Duration(milliseconds: ms)')]),
    'other-3': ('存檔失敗的 log 含曲名與網址', PERSISTENCE, [
        (SAVER, "'Saving the queue failed (${describeDatabaseError(error)})'",
         "'Saving the queue failed ($error)'")]),
    'other-4': ('正常關閉沒等最後一次存檔', EXIT_TEST, [
        (EXIT, '      ?ref.read(queueSaverProvider)?.idle,\n', '')]),
    'other-5': ('釋放播放器丟錯就直接結束，不等存檔', EXIT_TEST, [
        (EXIT, '    } catch (error) {\n', '    } catch (error) {\n      return AppExitResponse.exit;\n')]),
    # 組合測試沒有守的，證明由既有的測試守著。
    'guard-1': ('等網路滿 10 分鐘不停', EXISTING, [
        (PLAYBACK, 'now().difference(_waitingSince!).abs() >= wait.giveUpAfter;', 'false;')]),
    'guard-2': ('背景時間用完不停', EXISTING, [
        (PLAYBACK, 'if (_waitingSince == null || !_wantsToPlay) return;', 'if (true) return;')]),
    'guard-3': ('播好 30 秒之後再壞，不再重開', EXISTING, [
        (PLAYBACK, 'backend.position - _startFrom >= _healthyAfter', 'false')]),
    'guard-4': ('斷網時問不到下一首，回來後不再準備', EXISTING, [
        (PLAYBACK, 'error is! NetworkError || await _networkUp(track)', 'true')]),
    'guard-5': ('下一首多跳一首', EXISTING, [
        (QUEUE, 'if (index < entries.length - 1) return jumpTo(index + 1);',
         'if (index < entries.length - 1) {\n'
         '      return jumpTo(index + 2 < entries.length ? index + 2 : index + 1);\n'
         '    }')]),
    'guard-6': ('播完停著時照樣排下一首', EXISTING, [
        (PLAYBACK, 'if (!_sounded || _finished || _phase', 'if (!_sounded || _phase')]),
}


def run(name):
    why, tests, edits = BUGS[name]
    saved = {file: pathlib.Path(file).read_text() for file, _, _ in edits}
    try:
        for file, now, back in edits:
            path = pathlib.Path(file)
            text = path.read_text()
            assert text.count(now) == 1, f'{name}: {file} has {text.count(now)} of {now!r}'
            path.write_text(text.replace(now, back))
        done = subprocess.run(['flutter', 'test', '--no-pub', '-r', 'expanded', *tests],
                              capture_output=True, text=True, timeout=400,
                              stdin=subprocess.DEVNULL)
    finally:
        for file, text in saved.items():
            pathlib.Path(file).write_text(text)
    lines = (done.stdout + done.stderr).replace(str(pathlib.Path.cwd().parent), '<repo>')
    lines = [re.sub(r'\s+$', '', line)[:420] for line in lines.splitlines()]
    noise = re.compile(r'loading|^ *package:|WARNING \(drift\)|^Try to follow|^Here is the stack|^#\d|^<asynchronous|^This warning|^Failing tests|^  <repo>|scenario\.dart \d|^\d\d:\d\d \+\d+( -\d+)?: (?!.*\[E\])')
    kept = [line for line in lines if line and not noise.search(line)]
    verdict = {0: '沒有變紅', 1: '變紅'}.get(done.returncode, f'退出碼 {done.returncode}')
    if any('Failed to load' in line or 'Compilation failed' in line for line in lines):
        verdict = '編譯不過，不算'
    return f'=== {name} {why}：{verdict}\n' + '\n'.join(kept[:60]) + '\n'


if __name__ == '__main__':
    out = pathlib.Path(__file__).with_name('put-back.txt')
    names = sys.argv[1:] or list(BUGS)
    report = []
    for name in names:
        report.append(run(name))
        print(report[-1].splitlines()[0], flush=True)
    commit = subprocess.run(['git', 'rev-parse', '--short', 'HEAD'],
                            capture_output=True, text=True).stdout.strip()
    out.write_text(f'在 {commit} 上跑。\n\n' + '\n'.join(report))

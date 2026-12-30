import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/playback/volume.dart';

import 'temporary_app.dart';

/// 440 Hz、振幅 0.001（-60 dB，幾乎聽不到）的 WAV，和 `TemporaryApp` 的歌一樣長。
Uint8List quietTone() {
  const rate = 48000;
  final samples = Int16List(rate * 200);
  for (var i = 0; i < samples.length; i++) {
    samples[i] = (_peak * math.sin(2 * math.pi * 440 * i / rate)).round();
  }
  final header = ByteData(44);
  void text(int at, String s) {
    for (var i = 0; i < 4; i++) {
      header.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  text(0, 'RIFF');
  text(8, 'WAVE');
  text(12, 'fmt ');
  text(36, 'data');
  header
    ..setUint32(4, 36 + samples.lengthInBytes, Endian.little)
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, rate, Endian.little)
    ..setUint32(28, rate * 2, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little)
    ..setUint32(40, samples.lengthInBytes, Endian.little);
  return Uint8List.fromList([
    ...header.buffer.asUint8List(),
    ...samples.buffer.asUint8List(),
  ]);
}

const _peak = 33;

/// Windows 收到的這個 App 的聲音有多大（`tool/winpc/peak.ps1`），和該有
/// 的比：差 1 dB 以內。Windows 自己的音量（這個 App 的與整個系統的）不能變。
class Loudness {
  Loudness(this.app);

  final TemporaryApp app;
  String? _windows;

  Future<void> expectLevel(String step, Volume volume) async {
    await app.run.wait(const Duration(seconds: 2));
    final result = (await app.tester.runAsync(
      () => Process.run('powershell', [
        '-NoProfile',
        '-ExecutionPolicy',
        'Bypass',
        '-File',
        r'C:\fmp-wt\app\tool\winpc\peak.ps1',
        '-AppPid',
        '$pid',
      ]),
    ))!;
    final line = '${result.stdout}'.trim();
    final [peak, session, system] = [
      for (final part in line.split(' ')) double.parse(part.split('=')[1]),
    ];
    final wanted = _peak / 32768 * volume.gain;
    String db(double v) =>
        v <= 0 ? '-inf' : (20 * math.log(v) / math.ln10).toStringAsFixed(1);
    // ignore: avoid_print -- 證據，存進 output.log。
    print('[volume] $step: ${db(peak)} dB, wanted ${db(wanted)} dB ($line)');
    if (volume.gain == 0) {
      expect(peak, 0, reason: step);
    } else {
      expect(
        20 * math.log(peak / wanted) / math.ln10,
        closeTo(0, 1),
        reason: step,
      );
    }
    _windows ??= '$session $system';
    expect('$session $system', _windows, reason: 'Windows volumes changed');
  }
}

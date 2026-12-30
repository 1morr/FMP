import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/domain/audio_stream.dart';

/// 向音源再要一次同一首的串流：網址過期或壞掉時用。要不到時丟錯誤分類；整個
/// 沒有網路時不問音源，丟 [NetworkAway]。[refused] 是伺服器有回應，但給的不能用
/// （拒絕、不是同一個檔、轉去不能連的地方）：那就是有網路，直接問。[denied] 是其中
/// 伺服器拒絕這個網址的（401、403、410），要告訴音源。
typedef RenewStream = Future<AudioStream> Function({bool refused, bool denied});

/// 整個沒有網路，不是這一首的網址壞了（決定 0155）：值得等，不算失敗。
class NetworkAway implements Exception {
  const NetworkAway();

  @override
  String toString() => 'NetworkAway';
}

/// 音訊後端：宿主自己的播放器介面（brief〈播放〉）。Android、iOS、macOS 的實作
/// 用 just_audio，Windows 用 media_kit（`playback/backends/`）；依平台挑哪個
/// 在 `platform/audio_backend.dart`。
///
/// 放目前這條串流（載入、播放、暫停、跳到某個位置、狀態與錯誤），加上
/// 預載的下一條（[preload]）：原生播放器把它排在後面、自己決定什麼時候先
/// 緩衝它的開頭，目前這條播完就接著播它，[load] 它時換過去、不重開（事實
/// I4、K4）。
///
/// 串流的網址會過期、連線會斷，這由音訊後端自己處理：呼叫端給 [RenewStream]，
/// 後端在需要時換一條新的、從同一個位置接著播，救不回來才報失敗。沒有網路時
/// （[NetworkAway]）還有聲音就由後端繼續試；緩衝的也播完了就報
/// [AudioBackendError.networkAway] 並放手，之後的等待與重開由呼叫端負責。
///
/// 實作負責把原生播放器的錯誤轉成錯誤分類（[AudioBackendError]），呼叫端
/// 負責寫 log。[state] 與 [states] 從載入起才有意義；實作不寫 log，也不在
/// [AudioBackendError.detail] 以外帶出原生訊息。
abstract interface class AudioBackend {
  /// 目前的狀態。
  AudioBackendState get state;

  /// 狀態每變一次發一次（含位置前進），不重播目前的值，讀 [state] 拿。
  Stream<AudioBackendState> get states;

  /// 開啟 [stream]，請求時帶上它的 header；開好後停在開頭、不自動播放。
  /// 取代原本放的串流與預載。開不了時先把 [state] 改成 failed，再丟
  /// [AudioBackendError]。還沒開好就被下一次 [load] 取代時直接回來，不丟錯，
  /// 狀態歸下一次。
  ///
  /// [stream] 是預載的那條（同一個物件）時換過去、不重開；已經自己接過去、
  /// 正在放它時什麼都不做（照舊在播就接著播）。
  ///
  /// [stream] 過期或壞掉時用 [renew] 換；沒給就不換。
  Future<void> load(AudioStream stream, {RenewStream? renew});

  /// 把 [stream] 排在目前這條後面，取代原本預載的；null 清掉預載。原生
  /// 播放器自己決定什麼時候開始緩衝它。目前這條播完時接著播它：先為目前
  /// 這條報一次 [AudioBackendStatus.completed]，之後的 [state] 是它的
  /// （[AudioBackendState.stream]）。還沒有目前這條（沒載入、載入中、
  /// 失敗），或目前這條已經播完時什麼都不做。預載的串流開不了時這裡不報，換過去才報（事實 I4）。
  Future<void> preload(AudioStream? stream, {RenewStream? renew});

  /// 開始或繼續播放。不等播完。
  Future<void> play();

  Future<void> pause();

  /// 跳到 [position]，播放中就從那裡接著播。之後的 [state] 從那裡報位置。
  Future<void> seek(Duration position);

  /// 這個 App 自己的音量，不動系統的：[gain] 是波形乘上的倍數（0 沒有聲音，
  /// 1 照原樣），不是滑桿的位置。馬上生效，換歌、換到預載的那條、播放器壞掉
  /// 換新的都留著；還沒載入過也能設，第一個聲音出來前就已經是它。沒設過是 1。
  Future<void> setVolume(double gain);

  /// 停止並釋放原生播放器；之後不能再用。
  Future<void> dispose();
}

/// 後端的處理狀態，照 just_audio 的 `ProcessingState` 加上 [failed]。
enum AudioBackendStatus {
  /// 沒有載入串流。
  idle,

  /// 正在開啟串流。
  loading,

  /// 開好了但資料不夠，等網路。
  buffering,

  /// 可以播（是否在播看 [AudioBackendState.playing]）。
  ready,

  /// 播到結尾。
  completed,

  /// 播放中出錯，原因在 [AudioBackendState.error]。
  failed,
}

class AudioBackendState {
  const AudioBackendState({
    this.stream,
    this.status = AudioBackendStatus.idle,
    this.playing = false,
    this.position = Duration.zero,
    this.duration,
    this.error,
  });

  /// 這個狀態屬於哪一條串流（[AudioBackend.load] 或 [AudioBackend.preload]
  /// 收到的那個物件）；沒載入過是 null。呼叫端用 [identical] 比，認出遲到的
  /// 舊狀態與自己接過去的預載。
  final AudioStream? stream;

  final AudioBackendStatus status;

  /// 使用者要它播（按了播放、沒按暫停）；[status] 是 [AudioBackendStatus.buffering]
  /// 時也可能是真，這時還沒出聲。
  final bool playing;

  final Duration position;

  /// 串流的長度；還不知道時是 null。後端回報 0 時照實給 0（事實 I4、W4）。
  final Duration? duration;

  /// [status] 是 [AudioBackendStatus.failed] 時的原因。
  final AudioBackendError? error;

  AudioBackendState copyWith({
    AudioBackendStatus? status,
    bool? playing,
    Duration? position,
    Duration? Function()? duration,
    AudioBackendError? Function()? error,
  }) => AudioBackendState(
    stream: stream,
    status: status ?? this.status,
    playing: playing ?? this.playing,
    position: position ?? this.position,
    duration: duration == null ? this.duration : duration(),
    error: error == null ? this.error : error(),
  );

  @override
  bool operator ==(Object other) =>
      other is AudioBackendState &&
      identical(other.stream, stream) &&
      other.status == status &&
      other.playing == playing &&
      other.position == position &&
      other.duration == duration &&
      other.error == error;

  @override
  int get hashCode => Object.hash(
    identityHashCode(stream),
    status,
    playing,
    position,
    duration,
    error,
  );

  @override
  String toString() =>
      'AudioBackendState(${status.name}, playing: $playing, '
      '$position / $duration, $error)';
}

/// 原生播放器的錯誤，已轉成錯誤分類。
class AudioBackendError implements Exception {
  const AudioBackendError(
    this.category,
    this.detail, {
    this.worthReopening = true,
    this.refused = false,
  }) : networkAway = false;

  /// 整個沒有網路，緩衝的也播完了：後端不再試，網路回來後由呼叫端重開。
  const AudioBackendError.networkAway()
    : category = const NetworkError(),
      detail = 'the network is away',
      worthReopening = true,
      refused = false,
      networkAway = true;

  final AppError category;

  /// 原生播放器的代碼與訊息，只寫進 log（log 門面會遮蔽網址）。
  final String detail;

  /// 重新載入一次可能就好了（播放器自己出錯）。false 是串流剛剛才換過網址、
  /// 還是拿不到，再載入也一樣。
  final bool worthReopening;

  /// 伺服器有回應、明白拒絕：有網路，是這一首壞了，不用再看網路在不在。
  final bool refused;

  /// 沒有網路，不是這一首壞了。
  final bool networkAway;

  @override
  bool operator ==(Object other) =>
      other is AudioBackendError &&
      other.category.toString() == category.toString() &&
      other.detail == detail &&
      other.worthReopening == worthReopening &&
      other.refused == refused &&
      other.networkAway == networkAway;

  @override
  int get hashCode => Object.hash(
    category.toString(),
    detail,
    worthReopening,
    refused,
    networkAway,
  );

  @override
  String toString() => 'AudioBackendError($category: $detail)';
}

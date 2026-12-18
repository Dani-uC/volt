// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'voltsim_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Japanese (`ja`).
class VoltSimLocalizationsJa extends VoltSimLocalizations {
  VoltSimLocalizationsJa([String locale = 'ja']) : super(locale);

  @override
  String get aiAddImage => '回路図の画像を追加';

  @override
  String aiAgoDays(int n) {
    return '$n日前';
  }

  @override
  String aiAgoHours(int n) {
    return '$n時間前';
  }

  @override
  String aiAgoMin(int n) {
    return '$n分前';
  }

  @override
  String get aiAgoNow => 'たった今';

  @override
  String get aiApplied => '適用しました';

  @override
  String get aiApply => 'キャンバスに適用';

  @override
  String get aiAskHint => 'Voltに質問';

  @override
  String get aiAskIntro => '回路について質問するか、回路を作ってもらいましょう。';

  @override
  String get aiAssumptions => '仮定';

  @override
  String get aiBadAnswer => '良くない回答';

  @override
  String aiBuildError(String error) {
    return 'その回路は使えなかったため、何も変更されていません：$error';
  }

  @override
  String get aiBuildFromImage => '画像から作る';

  @override
  String get aiBuildItInVoltSim => 'VoltSimで作る';

  @override
  String get aiBuilding => 'VoltSimで作成中…';

  @override
  String get aiCanSee =>
      'キャンバスの内容と最新のシミュレーション結果が見えます（電圧と電流を見るには先に実行を押してください）。回路図や手描きの図の写真を添付すると、VoltSimで組み立て、推測した点もすべて一覧にします。';

  @override
  String get aiChooseGallery => 'ギャラリーから選択';

  @override
  String get aiCopied => 'コピーしました';

  @override
  String get aiCopy => 'コピー';

  @override
  String get aiCouldntHear => '聞き取れませんでした。もう一度お試しください。';

  @override
  String aiDeleteChatBody(String title) {
    return '「$title」とすべてのメッセージが削除されます。';
  }

  @override
  String get aiDeleteChatTitle => 'このチャットを削除しますか？';

  @override
  String get aiDeleteChatTooltip => 'チャットを削除';

  @override
  String aiDiffAdd(String items) {
    return '追加：$items';
  }

  @override
  String aiDiffMore(int count) {
    return '…ほか$count件の変更';
  }

  @override
  String aiDiffRemove(String items) {
    return '削除：$items';
  }

  @override
  String aiDiffWires(Object before, Object after) {
    return '配線：$before → $after';
  }

  @override
  String get aiDismiss => '閉じる';

  @override
  String get aiDismissed => '閉じました';

  @override
  String get aiDoubleCheck => '確認してください';

  @override
  String get aiEdit => '編集';

  @override
  String aiEngineProblem(String message) {
    return 'VoltSimがこの回路の問題を報告しました：$message。元に戻せます。';
  }

  @override
  String get aiGoodAnswer => '良い回答';

  @override
  String get aiHeaderAnalog => 'あなたのVoltSim AI・アナログ';

  @override
  String get aiHeaderDigital => 'あなたのVoltSim AI・デジタル';

  @override
  String get aiHi => 'こんにちは、Voltです！';

  @override
  String get aiListening => '聞き取り中…';

  @override
  String get aiLoadError => '回路の読み込み中に問題が発生しました。';

  @override
  String get aiMicPermission => 'アシスタントと話すにはマイクへのアクセスを許可してください。';

  @override
  String get aiNewChat => '新しいチャット';

  @override
  String get aiNoInternet => 'インターネットに接続されていません';

  @override
  String get aiNoSavedChats => '保存されたチャットはまだありません。';

  @override
  String get aiOfflineError => 'インターネットに接続されていません。ネットワークを確認してもう一度お試しください。';

  @override
  String get aiPastChats => '過去のチャット';

  @override
  String get aiPictureError => 'その画像は使用できませんでした。';

  @override
  String get aiProposedChanges => '回路への変更案';

  @override
  String aiProposedCircuit(int parts, int wires) {
    return '提案された回路 — 部品$parts個、配線$wires本';
  }

  @override
  String get aiReplacesCanvas => 'キャンバスの内容が置き換えられます。元に戻せます。';

  @override
  String get aiSend => '送信';

  @override
  String get aiSignInRequired => 'AIアシスタントを使うにはログインしてください。';

  @override
  String get aiSimFound => 'シミュレーターのテスト実行で見つかった問題';

  @override
  String get aiSpeak => '話す';

  @override
  String get aiStatusFixing => '問題が見つかりました。Voltが修正中です…';

  @override
  String get aiStatusTesting => 'シミュレーターで回路をテスト中…';

  @override
  String get aiStatusTestingFixed => '修正した回路をテスト中…';

  @override
  String get aiStop => '停止';

  @override
  String get aiStopped => '停止しました。';

  @override
  String get aiSuggestCounter => '2ビットのバイナリカウンターを作って';

  @override
  String get aiSuggestExplain => '私の回路を説明して';

  @override
  String get aiSuggestExplainDigital => '私の回路が何をするか説明して';

  @override
  String get aiSuggestHalfAdder => '2つのトグルスイッチとLEDで半加算器を作って';

  @override
  String get aiSuggestLed9v => '9 Vで動くLED回路を作って';

  @override
  String get aiSuggestRcFilter => '1 kHzのRCローパスフィルターを作って';

  @override
  String get aiSuggestWhyNot => '回路が動かないのはなぜ？';

  @override
  String get aiTakePhoto => '写真を撮る';

  @override
  String get aiTestRanClean => 'シミュレーターでテスト実行しました：問題なく動作します。';

  @override
  String get aiTestRanFixed => 'シミュレーターでテスト実行しました。Voltが問題を見つけて修正し、問題なく動作します。';

  @override
  String get aiThanksBad => 'ありがとうございます。Voltの改善に役立ちます。';

  @override
  String get aiThanksGood => 'フィードバックありがとうございます！';

  @override
  String get aiThinking => 'Voltが考えています…';

  @override
  String get aiUndo => '元に戻す';

  @override
  String get aiUndone => '元に戻しました';

  @override
  String get aiVoiceUnavailable => '音声入力は利用できません。マイクと音声認識の権限を確認してください。';

  @override
  String get commonCancel => 'キャンセル';

  @override
  String get commonClose => '閉じる';

  @override
  String get commonDelete => '削除';

  @override
  String get commonDone => '完了';

  @override
  String get commonRetry => '再試行';

  @override
  String get commonTryAgain => 'もう一度試す';
}

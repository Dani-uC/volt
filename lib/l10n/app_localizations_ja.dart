// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Japanese (`ja`).
class AppLocalizationsJa extends AppLocalizations {
  AppLocalizationsJa([String locale = 'ja']) : super(locale);

  @override
  String get appName => 'Volt';

  @override
  String get navLearn => '学ぶ';

  @override
  String get navLab => 'ラボ';

  @override
  String get navCommunity => 'コミュニティ';

  @override
  String get navProfile => 'プロフィール';

  @override
  String get commonCancel => 'キャンセル';

  @override
  String get settingsTitle => '設定';

  @override
  String get settingsPreferences => '環境設定';

  @override
  String get settingsNotifications => '通知';

  @override
  String get settingsLanguage => '言語';

  @override
  String get settingsLanguageChoose => '言語を選択';

  @override
  String get settingsSoundTitle => '効果音';

  @override
  String get settingsSoundSubtitle => 'レッスン、回答、バッジの音。VoltSimには専用のスイッチがあります。';

  @override
  String get settingsCommunity => 'コミュニティ';

  @override
  String get settingsInstructor => '認定インストラクターに応募する';

  @override
  String get settingsPrivacyAccount => 'プライバシーとアカウント';

  @override
  String get settingsPrivacyPolicy => 'プライバシーポリシー';

  @override
  String get settingsDeleteAccount => 'アカウントを削除';

  @override
  String get settingsLogOut => 'ログアウト';

  @override
  String get authSignInSubtitle => 'ログインして、電子工学の学習を続けましょう。';

  @override
  String get authEmail => 'メールアドレス';

  @override
  String get authPassword => 'パスワード';

  @override
  String get authForgotPassword => 'パスワードをお忘れですか？';

  @override
  String get authLogIn => 'ログイン';

  @override
  String get authContinueWithGoogle => 'Googleで続行';

  @override
  String get authSignUp => '新規登録';

  @override
  String get authFullName => '氏名';

  @override
  String get authConfirmPassword => 'パスワード（確認）';

  @override
  String get authCreateAccount => 'アカウントを作成';

  @override
  String get authSignUpWithGoogle => 'Googleで登録';

  @override
  String get authAlreadyHaveAccount => 'すでにアカウントをお持ちですか？';

  @override
  String get authResetPassword => 'パスワードをリセット';

  @override
  String get authSendLink => 'リンクを送信';

  @override
  String get authOr => 'または';

  @override
  String get aiOfflineError => 'インターネットに接続されていません。ネットワークを確認してもう一度お試しください。';

  @override
  String get aiSignInRequired => 'AIアシスタントを使うにはログインしてください。';

  @override
  String get commonClose => '閉じる';

  @override
  String get commonDone => '完了';

  @override
  String get commonTryAgain => 'もう一度試す';

  @override
  String get aiHeaderDigital => 'あなたのVoltSim AI・デジタル';

  @override
  String get aiHeaderAnalog => 'あなたのVoltSim AI・アナログ';

  @override
  String get aiPastChats => '過去のチャット';

  @override
  String get aiNewChat => '新しいチャット';

  @override
  String get aiSuggestExplainDigital => '私の回路が何をするか説明して';

  @override
  String get aiSuggestCounter => '2ビットのバイナリカウンターを作って';

  @override
  String get aiSuggestHalfAdder => '2つのトグルスイッチとLEDで半加算器を作って';

  @override
  String get aiSuggestExplain => '私の回路を説明して';

  @override
  String get aiSuggestWhyNot => '回路が動かないのはなぜ？';

  @override
  String get aiSuggestLed9v => '9 Vで動くLED回路を作って';

  @override
  String get aiSuggestRcFilter => '1 kHzのRCローパスフィルターを作って';

  @override
  String get aiHi => 'こんにちは、Voltです！';

  @override
  String get aiAskIntro => '回路について質問するか、回路を作ってもらいましょう。';

  @override
  String get aiCanSee =>
      'キャンバスの内容と最新のシミュレーション結果が見えます（電圧と電流を見るには先に実行を押してください）。回路図や手描きの図の写真を添付すると、VoltSimで組み立て、推測した点もすべて一覧にします。';

  @override
  String get aiBuildFromImage => '画像から作る';

  @override
  String get aiCopy => 'コピー';

  @override
  String get aiEdit => '編集';

  @override
  String get aiNoInternet => 'インターネットに接続されていません';

  @override
  String aiBuildError(String error) {
    return 'その回路は使えなかったため、何も変更されていません：$error';
  }

  @override
  String aiDiffAdd(String items) {
    return '追加：$items';
  }

  @override
  String aiDiffRemove(String items) {
    return '削除：$items';
  }

  @override
  String aiDiffMore(int count) {
    return '…ほか$count件の変更';
  }

  @override
  String aiDiffWires(Object before, Object after) {
    return '配線：$before → $after';
  }

  @override
  String aiProposedCircuit(int parts, int wires) {
    return '提案された回路 — 部品$parts個、配線$wires本';
  }

  @override
  String get aiProposedChanges => '回路への変更案';

  @override
  String get aiReplacesCanvas => 'キャンバスの内容が置き換えられます。元に戻せます。';

  @override
  String get aiTestRanFixed => 'シミュレーターでテスト実行しました。Voltが問題を見つけて修正し、問題なく動作します。';

  @override
  String get aiTestRanClean => 'シミュレーターでテスト実行しました：問題なく動作します。';

  @override
  String get aiSimFound => 'シミュレーターのテスト実行で見つかった問題';

  @override
  String get aiAssumptions => '仮定';

  @override
  String get aiDoubleCheck => '確認してください';

  @override
  String aiEngineProblem(String message) {
    return 'VoltSimがこの回路の問題を報告しました：$message。元に戻せます。';
  }

  @override
  String get aiApply => 'キャンバスに適用';

  @override
  String get aiDismiss => '閉じる';

  @override
  String get aiBuilding => 'VoltSimで作成中…';

  @override
  String get aiApplied => '適用しました';

  @override
  String get aiUndo => '元に戻す';

  @override
  String get aiUndone => '元に戻しました';

  @override
  String get aiDismissed => '閉じました';

  @override
  String get aiBuildItInVoltSim => 'VoltSimで作る';

  @override
  String get aiAddImage => '回路図の画像を追加';

  @override
  String get aiAskHint => 'Voltに質問';

  @override
  String get aiSpeak => '話す';

  @override
  String get aiStop => '停止';

  @override
  String get aiSend => '送信';

  @override
  String get aiListening => '聞き取り中…';

  @override
  String get aiDeleteChatTitle => 'このチャットを削除しますか？';

  @override
  String aiDeleteChatBody(String title) {
    return '「$title」とすべてのメッセージが削除されます。';
  }

  @override
  String get aiChooseGallery => 'ギャラリーから選択';

  @override
  String get aiTakePhoto => '写真を撮る';

  @override
  String get aiMicPermission => 'アシスタントと話すにはマイクへのアクセスを許可してください。';

  @override
  String get aiCouldntHear => '聞き取れませんでした。もう一度お試しください。';

  @override
  String get aiVoiceUnavailable => '音声入力は利用できません。マイクと音声認識の権限を確認してください。';

  @override
  String get aiPictureError => 'その画像は使用できませんでした。';

  @override
  String get aiCopied => 'コピーしました';

  @override
  String get aiStatusTesting => 'シミュレーターで回路をテスト中…';

  @override
  String get aiStatusFixing => '問題が見つかりました。Voltが修正中です…';

  @override
  String get aiStatusTestingFixed => '修正した回路をテスト中…';

  @override
  String get aiThanksGood => 'フィードバックありがとうございます！';

  @override
  String get aiThanksBad => 'ありがとうございます。Voltの改善に役立ちます。';

  @override
  String get aiGoodAnswer => '良い回答';

  @override
  String get aiBadAnswer => '良くない回答';

  @override
  String get aiLoadError => '回路の読み込み中に問題が発生しました。';

  @override
  String get aiThinking => 'Voltが考えています…';

  @override
  String get aiStopped => '停止しました。';

  @override
  String get aiNoSavedChats => '保存されたチャットはまだありません。';

  @override
  String get aiDeleteChatTooltip => 'チャットを削除';

  @override
  String get commonDelete => '削除';

  @override
  String get aiAgoNow => 'たった今';

  @override
  String aiAgoMin(int n) {
    return '$n分前';
  }

  @override
  String aiAgoHours(int n) {
    return '$n時間前';
  }

  @override
  String aiAgoDays(int n) {
    return '$n日前';
  }

  @override
  String get lessonAnswerToMove => '続けるにはこの問題に答えてください。';

  @override
  String get lessonOutOfHeartsTitle => 'ハートがなくなりました';

  @override
  String get lessonOutOfHeartsBody => 'ハートがなくなりました。レッスンを最初からやり直しますか？';

  @override
  String get lessonLeave => '退出';

  @override
  String get lessonTryAgain => 'もう一度挑戦';

  @override
  String get lessonNotPassedTitle => 'まだ合格していません';

  @override
  String lessonNotPassedBody(int percent, int passMark) {
    return 'スコアは100点中$percent点です。合格には$passMark点が必要で、合格するまで次のモジュールはロックされたままです。モジュールを復習して、もう一度挑戦してください。';
  }

  @override
  String get lessonQuitTitle => 'レッスンを終了しますか？';

  @override
  String get lessonQuitBody => 'このレッスンの進捗は失われます。';

  @override
  String get lessonKeepGoing => '続ける';

  @override
  String get lessonQuit => '終了';

  @override
  String get lessonCloseTooltip => 'レッスンを閉じる';

  @override
  String get lessonSaveErrPrevious =>
      'まずこのコースの前のレッスンを終えてから、このレッスンをやり直すとXPを獲得できます。';

  @override
  String get lessonSaveErrAssessment => '合格を記録できませんでした。接続を確認して、もう一度評価を受けてください。';

  @override
  String get lessonSaveErrUnpublished => 'このレッスンはまだ公開されていないため、XPは獲得できません。';

  @override
  String get lessonSaveErrOffline => '接続がありません。オンラインになったらレッスンをやり直して保存してください。';

  @override
  String get lessonSaveErrGeneric => '進捗を保存できませんでした。レッスンをやり直して、もう一度お試しください。';

  @override
  String get lessonAsk => '質問';

  @override
  String get lessonAskInCommunity => 'コミュニティで質問';

  @override
  String get lessonHint => 'ヒント';

  @override
  String get lessonSelectAllCorrect => '正しい答えをすべて選んでください。';

  @override
  String get lessonSubmitCircuit => '回路を提出';

  @override
  String get lessonCircuitMust => '回路の条件';

  @override
  String get lessonBuildInVoltSim => 'VOLTSIMで組み立てる';

  @override
  String lessonEditCircuit(int count) {
    return '回路を編集（$count個の部品を提出済み）';
  }

  @override
  String get lessonFormula => '公式';

  @override
  String get lessonToolkitSoFar => 'ここまでのツールキット';

  @override
  String get lessonUpNext => '次へ';

  @override
  String get lessonContinue => '続ける';

  @override
  String get lessonCheck => '確認';

  @override
  String get lessonResetAnswer => '答えをリセット';

  @override
  String get lessonDeleteLast => '最後を削除';

  @override
  String get lessonPraise1 => 'お見事！';

  @override
  String get lessonPraise2 => 'いいね！';

  @override
  String get lessonPraise3 => '正解！';

  @override
  String get lessonPraise4 => 'その通り！';

  @override
  String get lessonNotQuite => '惜しい';

  @override
  String get lessonNotMet => '未達成：';

  @override
  String get lessonCorrectAnswer => '正解：';

  @override
  String get lessonNotSureWhy => '理由がわかりませんか？ ';

  @override
  String get lessonCheckWhy => '理由を見る…';

  @override
  String get commonRetry => '再試行';

  @override
  String get labTitle => '回路ラボ';

  @override
  String get labLoadError => '回路を読み込めませんでした。';

  @override
  String get labSimTitle => '回路シミュレーター';

  @override
  String get labSimSubtitle => '新しい回路・作って、試して、探究しよう';

  @override
  String labRemoveTitle(String name) {
    return '「$name」を削除しますか？';
  }

  @override
  String get labRemoveBody => 'この一覧から削除されるだけです。保存したファイルは元の場所に残ります。';

  @override
  String get labRemove => '削除';

  @override
  String get labRemoveFromList => '一覧から削除';

  @override
  String get leaderboardTitle => 'ランキング';

  @override
  String get leaderboardEmpty => 'このリーグにはまだ誰もいません。';

  @override
  String get leaderboardFindMe => '自分を探す';

  @override
  String leaderboardXp(Object xp) {
    return '$xp XP';
  }

  @override
  String get leaderboardLeagues => 'リーグ';

  @override
  String get leaderboardWorldwide => '世界';

  @override
  String get leaderboardAroundYou => 'あなたの周辺';

  @override
  String leaderboardYouAre(Object rank) {
    return 'あなたは$rank位';
  }

  @override
  String get leaderboardTopLeague => 'あなたは最上位リーグにいます';

  @override
  String leaderboardXpTo(Object xp, String league) {
    return '$leagueまであと$xp XP';
  }

  @override
  String get leaderboardYou => 'あなた';

  @override
  String pathComingSoon(String title) {
    return '$titleは近日公開です';
  }

  @override
  String get pathOpenError => 'レッスンを開けませんでした。もう一度お試しください。';

  @override
  String get notifIntro => '学習の旅とつながり続けましょう。';

  @override
  String get notifRoutine => '学習のルーティン';

  @override
  String get notifDailyReminder => '毎日のリマインダー';

  @override
  String get notifDailyReminderSub => '学習を続けて連続記録を保つための、やさしいお知らせです。';

  @override
  String get notifReminderTime => 'リマインダーの時刻';

  @override
  String get notifUpdates => 'VOLTからのお知らせ';

  @override
  String get notifMessages => 'Voltからのメッセージ';

  @override
  String get notifMessagesSub => 'お知らせや個人向けの更新を、アプリを閉じていても受け取れます。';

  @override
  String get notifInbox => '受信トレイ';

  @override
  String get notifEmptyTitle => 'まだ何もありません';

  @override
  String get notifEmptySub => 'Voltからのお知らせや励ましのメッセージがここに表示されます。';

  @override
  String get notifBlocked => '通知がブロックされています。スマートフォンの設定でVoltの通知を許可してください。';

  @override
  String get notifNotEnabled =>
      'プッシュ通知が有効になりませんでした。スマートフォンの設定でVoltの通知を許可してから、もう一度お試しください。';

  @override
  String get deleteWarning => 'アカウントは完全に削除されます。元に戻すことはできません。';

  @override
  String get deleteWhatErased => '削除される内容';

  @override
  String get deleteErased1 => 'プロフィール、XP、連続記録、レベル、バッジ、リーグ';

  @override
  String get deleteErased2 => 'レッスンの進捗と評価の受験履歴';

  @override
  String get deleteErased3 => '保存した回路とAIアシスタントのチャット';

  @override
  String get deleteErased4 => 'コミュニティの投稿、コメント、投票、アップロードしたファイル';

  @override
  String get deleteErased5 => 'ログイン情報。このメールアドレスではログインできなくなります';

  @override
  String get deleteTypeConfirm => '確認のため DELETE と入力してください';

  @override
  String get deleteButton => 'アカウントを完全に削除する';

  @override
  String get deleteReadPrivacy => 'プライバシーポリシーを読む';
}

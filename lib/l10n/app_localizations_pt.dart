// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Portuguese (`pt`).
class AppLocalizationsPt extends AppLocalizations {
  AppLocalizationsPt([String locale = 'pt']) : super(locale);

  @override
  String get appName => 'Volt';

  @override
  String get navLearn => 'Aprender';

  @override
  String get navLab => 'Laboratório';

  @override
  String get navCommunity => 'Comunidade';

  @override
  String get navProfile => 'Perfil';

  @override
  String get commonCancel => 'Cancelar';

  @override
  String get settingsTitle => 'Configurações';

  @override
  String get settingsPreferences => 'PREFERÊNCIAS';

  @override
  String get settingsNotifications => 'Notificações';

  @override
  String get settingsLanguage => 'Idioma';

  @override
  String get settingsLanguageChoose => 'Escolher idioma';

  @override
  String get settingsSoundTitle => 'Efeitos sonoros';

  @override
  String get settingsSoundSubtitle =>
      'Lições, respostas e emblemas. O VoltSim tem seu próprio botão.';

  @override
  String get settingsCommunity => 'COMUNIDADE';

  @override
  String get settingsInstructor => 'Candidatar-se a instrutor verificado';

  @override
  String get settingsPrivacyAccount => 'PRIVACIDADE E CONTA';

  @override
  String get settingsPrivacyPolicy => 'Política de privacidade';

  @override
  String get settingsDeleteAccount => 'Excluir conta';

  @override
  String get settingsLogOut => 'Sair';

  @override
  String get authSignInSubtitle =>
      'Entre para continuar sua jornada de aprendizado em eletrônica.';

  @override
  String get authEmail => 'E-mail';

  @override
  String get authPassword => 'Senha';

  @override
  String get authForgotPassword => 'Esqueceu a senha?';

  @override
  String get authLogIn => 'Entrar';

  @override
  String get authContinueWithGoogle => 'Continuar com o Google';

  @override
  String get authSignUp => 'Cadastrar-se';

  @override
  String get authFullName => 'Nome completo';

  @override
  String get authConfirmPassword => 'Confirmar senha';

  @override
  String get authCreateAccount => 'Criar conta';

  @override
  String get authSignUpWithGoogle => 'Cadastrar-se com o Google';

  @override
  String get authAlreadyHaveAccount => 'Já tem uma conta?';

  @override
  String get authResetPassword => 'Redefinir senha';

  @override
  String get authSendLink => 'Enviar link';

  @override
  String get authOr => 'OU';

  @override
  String get aiOfflineError =>
      'Sem conexão com a Internet. Verifique sua rede e tente novamente.';

  @override
  String get aiSignInRequired => 'Entre para usar o assistente de IA.';

  @override
  String get commonClose => 'Fechar';

  @override
  String get commonDone => 'Concluído';

  @override
  String get commonTryAgain => 'Tentar novamente';

  @override
  String get aiHeaderDigital => 'Sua IA do VoltSim · Digital';

  @override
  String get aiHeaderAnalog => 'Sua IA do VoltSim · Analógico';

  @override
  String get aiPastChats => 'Conversas anteriores';

  @override
  String get aiNewChat => 'Nova conversa';

  @override
  String get aiSuggestExplainDigital => 'Explique o que meu circuito faz';

  @override
  String get aiSuggestCounter => 'Construa um contador binário de 2 bits';

  @override
  String get aiSuggestHalfAdder =>
      'Construa um meio somador com duas chaves e LEDs';

  @override
  String get aiSuggestExplain => 'Explique meu circuito';

  @override
  String get aiSuggestWhyNot => 'Por que meu circuito não funciona?';

  @override
  String get aiSuggestLed9v =>
      'Construa um circuito com LED alimentado por 9 V';

  @override
  String get aiSuggestRcFilter => 'Construa um filtro passa-baixa RC de 1 kHz';

  @override
  String get aiHi => 'Oi, eu sou o Volt!';

  @override
  String get aiAskIntro =>
      'Pergunte sobre seu circuito ou peça para eu construir um.';

  @override
  String get aiCanSee =>
      'Posso ver o que está na tela e os últimos resultados da simulação (pressione Executar primeiro para ver tensões e correntes). Anexe uma foto de um esquema ou desenho à mão e eu o construirei no VoltSim, listando tudo o que precisei supor.';

  @override
  String get aiBuildFromImage => 'Construir a partir de uma imagem';

  @override
  String get aiCopy => 'Copiar';

  @override
  String get aiEdit => 'Editar';

  @override
  String get aiNoInternet => 'Sem conexão com a Internet';

  @override
  String aiBuildError(String error) {
    return 'Não consegui usar esse circuito, então nada foi alterado: $error';
  }

  @override
  String aiDiffAdd(String items) {
    return 'Adicionar: $items';
  }

  @override
  String aiDiffRemove(String items) {
    return 'Remover: $items';
  }

  @override
  String aiDiffMore(int count) {
    return '…e mais $count alterações';
  }

  @override
  String aiDiffWires(Object before, Object after) {
    return 'Fios: $before → $after';
  }

  @override
  String aiProposedCircuit(int parts, int wires) {
    return 'Circuito proposto — $parts peças, $wires fios';
  }

  @override
  String get aiProposedChanges => 'Alterações propostas para o seu circuito';

  @override
  String get aiReplacesCanvas =>
      'Isso substitui o que está na tela. Você pode desfazer.';

  @override
  String get aiTestRanFixed =>
      'Testado no simulador. O Volt encontrou um problema, corrigiu-o e agora roda sem erros.';

  @override
  String get aiTestRanClean => 'Testado no simulador: roda sem erros.';

  @override
  String get aiSimFound => 'O teste no simulador encontrou';

  @override
  String get aiAssumptions => 'Suposições';

  @override
  String get aiDoubleCheck => 'Por favor, confira';

  @override
  String aiEngineProblem(String message) {
    return 'O VoltSim relatou um problema com este circuito: $message. Você pode desfazer.';
  }

  @override
  String get aiApply => 'Aplicar à tela';

  @override
  String get aiDismiss => 'Dispensar';

  @override
  String get aiBuilding => 'Construindo no VoltSim…';

  @override
  String get aiApplied => 'Aplicado';

  @override
  String get aiUndo => 'Desfazer';

  @override
  String get aiUndone => 'Desfeito';

  @override
  String get aiDismissed => 'Dispensado';

  @override
  String get aiBuildItInVoltSim => 'Construir no VoltSim';

  @override
  String get aiAddImage => 'Adicionar uma imagem de esquema';

  @override
  String get aiAskHint => 'Pergunte ao Volt';

  @override
  String get aiSpeak => 'Falar';

  @override
  String get aiStop => 'Parar';

  @override
  String get aiSend => 'Enviar';

  @override
  String get aiListening => 'Ouvindo…';

  @override
  String get aiDeleteChatTitle => 'Excluir esta conversa?';

  @override
  String aiDeleteChatBody(String title) {
    return '“$title” e todas as suas mensagens serão removidos.';
  }

  @override
  String get aiChooseGallery => 'Escolher da galeria';

  @override
  String get aiTakePhoto => 'Tirar uma foto';

  @override
  String get aiMicPermission =>
      'Permita o acesso ao microfone para falar com o assistente.';

  @override
  String get aiCouldntHear => 'Não consegui ouvir. Tente novamente.';

  @override
  String get aiVoiceUnavailable =>
      'A entrada de voz não está disponível. Verifique as permissões de microfone e reconhecimento de voz.';

  @override
  String get aiPictureError => 'Não foi possível usar essa imagem.';

  @override
  String get aiCopied => 'Copiado';

  @override
  String get aiStatusTesting => 'Testando o circuito no simulador…';

  @override
  String get aiStatusFixing => 'Problema encontrado. O Volt está corrigindo…';

  @override
  String get aiStatusTestingFixed => 'Testando o circuito corrigido…';

  @override
  String get aiThanksGood => 'Obrigado pelo feedback!';

  @override
  String get aiThanksBad => 'Obrigado, isso ajuda o Volt a melhorar.';

  @override
  String get aiGoodAnswer => 'Boa resposta';

  @override
  String get aiBadAnswer => 'Resposta ruim';

  @override
  String get aiLoadError => 'Algo deu errado ao carregar o circuito.';

  @override
  String get aiThinking => 'O Volt está pensando…';

  @override
  String get aiStopped => 'Interrompido.';

  @override
  String get aiNoSavedChats => 'Nenhuma conversa salva ainda.';

  @override
  String get aiDeleteChatTooltip => 'Excluir conversa';

  @override
  String get commonDelete => 'Excluir';

  @override
  String get aiAgoNow => 'agora mesmo';

  @override
  String aiAgoMin(int n) {
    return 'há $n min';
  }

  @override
  String aiAgoHours(int n) {
    return 'há $n h';
  }

  @override
  String aiAgoDays(int n) {
    return 'há $n d';
  }

  @override
  String get lessonAnswerToMove => 'Responda para continuar.';

  @override
  String get lessonOutOfHeartsTitle => 'Sem corações';

  @override
  String get lessonOutOfHeartsBody =>
      'Seus corações acabaram. Começar a lição novamente?';

  @override
  String get lessonLeave => 'Sair';

  @override
  String get lessonTryAgain => 'Tentar novamente';

  @override
  String get lessonNotPassedTitle => 'Ainda não aprovado';

  @override
  String lessonNotPassedBody(int percent, int passMark) {
    return 'Você fez $percent de 100. É preciso $passMark para passar, e o próximo módulo continua bloqueado até lá. Revise o módulo e tente novamente.';
  }

  @override
  String get lessonQuitTitle => 'Sair da lição?';

  @override
  String get lessonQuitBody => 'Seu progresso nesta lição será perdido.';

  @override
  String get lessonKeepGoing => 'Continuar';

  @override
  String get lessonQuit => 'Sair';

  @override
  String get lessonCloseTooltip => 'Fechar lição';

  @override
  String get lessonSaveErrPrevious =>
      'Conclua primeiro as lições anteriores deste curso e depois refaça esta para ganhar o XP.';

  @override
  String get lessonSaveErrAssessment =>
      'Não foi possível registrar sua aprovação. Verifique sua conexão e refaça a avaliação.';

  @override
  String get lessonSaveErrUnpublished =>
      'Esta lição ainda não foi publicada, então não dá XP.';

  @override
  String get lessonSaveErrOffline =>
      'Sem conexão. Refaça a lição quando estiver online para salvá-la.';

  @override
  String get lessonSaveErrGeneric =>
      'Não foi possível salvar seu progresso. Refaça a lição para tentar novamente.';

  @override
  String get lessonAsk => 'Perguntar';

  @override
  String get lessonAskInCommunity => 'Perguntar na comunidade';

  @override
  String get lessonHint => 'Dica';

  @override
  String get lessonSelectAllCorrect => 'Selecione todas as respostas corretas.';

  @override
  String get lessonSubmitCircuit => 'Enviar circuito';

  @override
  String get lessonCircuitMust => 'SEU CIRCUITO DEVE';

  @override
  String get lessonBuildInVoltSim => 'CONSTRUIR NO VOLTSIM';

  @override
  String lessonEditCircuit(int count) {
    return 'EDITAR CIRCUITO ($count peças enviadas)';
  }

  @override
  String get lessonFormula => 'FÓRMULA';

  @override
  String get lessonToolkitSoFar => 'Sua caixa de ferramentas até agora';

  @override
  String get lessonUpNext => 'A SEGUIR';

  @override
  String get lessonContinue => 'CONTINUAR';

  @override
  String get lessonCheck => 'VERIFICAR';

  @override
  String get lessonResetAnswer => 'Redefinir resposta';

  @override
  String get lessonDeleteLast => 'Apagar o último';

  @override
  String get lessonPraise1 => 'Ótimo trabalho!';

  @override
  String get lessonPraise2 => 'Muito bem!';

  @override
  String get lessonPraise3 => 'Correto!';

  @override
  String get lessonPraise4 => 'Na mosca!';

  @override
  String get lessonNotQuite => 'Quase';

  @override
  String get lessonNotMet => 'Não atendido: ';

  @override
  String get lessonCorrectAnswer => 'Resposta correta: ';

  @override
  String get lessonNotSureWhy => 'Não sabe por quê? ';

  @override
  String get lessonCheckWhy => 'Ver por quê…';

  @override
  String get commonRetry => 'Tentar novamente';

  @override
  String get labTitle => 'Laboratório de circuitos';

  @override
  String get labLoadError => 'Não foi possível carregar seus circuitos.';

  @override
  String get labSimTitle => 'Simulador de circuitos';

  @override
  String get labSimSubtitle => 'Novo circuito · construa, teste e explore';

  @override
  String labRemoveTitle(String name) {
    return 'Remover “$name”?';
  }

  @override
  String get labRemoveBody =>
      'Isso apenas o remove desta lista. Um arquivo que você salvou continua onde você o colocou.';

  @override
  String get labRemove => 'Remover';

  @override
  String get labRemoveFromList => 'Remover da lista';

  @override
  String get leaderboardTitle => 'Classificação';

  @override
  String get leaderboardEmpty => 'Ninguém nesta liga ainda.';

  @override
  String get leaderboardFindMe => 'Me encontrar';

  @override
  String leaderboardXp(Object xp) {
    return '$xp XP';
  }

  @override
  String get leaderboardLeagues => 'Ligas';

  @override
  String get leaderboardWorldwide => 'Mundial';

  @override
  String get leaderboardAroundYou => 'AO SEU REDOR';

  @override
  String leaderboardYouAre(Object rank) {
    return 'VOCÊ É O Nº $rank';
  }

  @override
  String get leaderboardTopLeague => 'Você está na liga mais alta';

  @override
  String leaderboardXpTo(Object xp, String league) {
    return '$xp XP para $league';
  }

  @override
  String get leaderboardYou => 'Você';

  @override
  String pathComingSoon(String title) {
    return '$title chega em breve';
  }

  @override
  String get pathOpenError =>
      'Não foi possível abrir a lição. Tente novamente.';

  @override
  String get notifIntro => 'Fique conectado à sua jornada de aprendizado.';

  @override
  String get notifRoutine => 'SUA ROTINA DE ESTUDOS';

  @override
  String get notifDailyReminder => 'Lembrete diário';

  @override
  String get notifDailyReminderSub =>
      'Um lembrete amigável para continuar aprendendo e manter sua sequência.';

  @override
  String get notifReminderTime => 'Horário do lembrete';

  @override
  String get notifUpdates => 'NOVIDADES DO VOLT';

  @override
  String get notifMessages => 'Mensagens do Volt';

  @override
  String get notifMessagesSub =>
      'Anúncios e novidades pessoais, mesmo com o app fechado.';

  @override
  String get notifInbox => 'SUA CAIXA DE ENTRADA';

  @override
  String get notifEmptyTitle => 'Nada aqui ainda';

  @override
  String get notifEmptySub =>
      'As novidades e os incentivos do Volt aparecerão aqui.';

  @override
  String get notifBlocked =>
      'As notificações estão bloqueadas. Permita-as para o Volt nas configurações do telefone.';

  @override
  String get notifNotEnabled =>
      'As notificações push não foram ativadas. Permita as notificações do Volt nas configurações do telefone e tente novamente.';

  @override
  String get deleteWarning =>
      'Isso exclui sua conta permanentemente. Não é possível desfazer.';

  @override
  String get deleteWhatErased => 'O que será apagado';

  @override
  String get deleteErased1 =>
      'Seu perfil, XP, sequência, nível, emblemas e liga';

  @override
  String get deleteErased2 =>
      'O progresso nas lições e as tentativas de avaliação';

  @override
  String get deleteErased3 =>
      'Os circuitos salvos e os chats do assistente de IA';

  @override
  String get deleteErased4 =>
      'Suas publicações, comentários, votos e arquivos enviados da comunidade';

  @override
  String get deleteErased5 =>
      'Seu acesso: você não poderá mais entrar com este e-mail';

  @override
  String get deleteTypeConfirm => 'Digite DELETE para confirmar';

  @override
  String get deleteButton => 'Excluir minha conta permanentemente';

  @override
  String get deleteReadPrivacy => 'Ler a política de privacidade';
}
